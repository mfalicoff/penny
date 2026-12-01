import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// To review or Done, for purchases and emailed receipts alike.
enum InboxFilter: String, Hashable {
    case toReview, done

    var receipts: ReceiptInboxFilter { self == .toReview ? .toAttach : .attached }
    var purchases: PurchaseInboxFilter { self == .toReview ? .toReview : .done }
}

/// What the iPad's detail pane (or the iPhone's sheet) shows.
enum InboxSelectionItem: Hashable, Identifiable {
    case purchase(String)
    case receipt(String)

    var id: String {
        switch self {
        case .purchase(let id): "purchase:\(id)"
        case .receipt(let id): "receipt:\(id)"
        }
    }
}

/// The Inbox (MAZ-291, `iphone-inbox-captured`, `ipad-inbox-captured`; formerly Receipts to
/// attach, MAZ-184): Apple Pay purchases above emailed receipts, To review (the default) and Done.
/// A purchase opens the purchase sheet (on iPad, the pane beside the list); an email opens its
/// receipts. Swipe a row for Discard. Opened from a notification, it opens that email once found.
struct InboxView: View {
    @Environment(ShellModel.self) private var shell
    /// The email a notification opened.
    var openItemID: String?
    @State private var filter: InboxFilter = .toReview
    @State private var rates = PurchaseRates()
    @State private var sheet: InboxSelectionItem?
    @State private var selectedEmail: InboxSelection?
    @State private var discardingEmail: WireReceiptInboxItem?
    @State private var addingAll = false
    @State private var problem: String?
    @State private var attachment: ReceiptAttachment?
    @State private var openedFromLink = false
    @State private var width: Double = 0
    @State private var reopenedCount = 0

    var body: some View {
        WorkspaceContent { ledger in
            let facts = shell.purchaseFacts(
                shell.purchaseInbox.list(filter.purchases), ledger: ledger, rates: rates)
            Group {
                if InboxColumns.isTwoColumn(width: width) {
                    InboxColumns(
                        list: AnyView(list(ledger: ledger, facts: facts, inPane: true)), selection: $sheet,
                        rates: rates,
                        listWidth: InboxColumns.listWidth(for: width))
                } else {
                    list(ledger: ledger, facts: facts, inPane: false)
                        .sheet(item: $sheet) { selection in
                            InboxSheet(selection: selection, rates: rates) { sheet = nil }
                                .environment(shell)
                        }
                }
            }
            .task(id: shell.purchaseInbox.list(filter.purchases).map(\.id)) {
                await rates.load(
                    shell.purchaseInbox.list(filter.purchases), home: ledger.currency, model: shell.rates)
            }
            .sheet(isPresented: $addingAll) {
                AddAllSheet(facts: facts.filter { !$0.item.isDone }, home: ledger.currency.rawValue) { failure in
                    addingAll = false
                    problem = failure
                }
                .environment(shell)
            }
        }
        .onGeometryChange(for: Double.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .navigationTitle("Inbox")
        .toolbarTitleDisplayModeInline()
        // The title is drawn over the list (it sits over the list's column on iPad, not the window).
        .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1) } }
        .navigationDestination(item: $selectedEmail) { selection in
            ReceiptInboxItemView(id: selection.id) { done in
                attachment = done
                selectedEmail = nil
            }
        }
        .refreshable { await refresh() }
        .task(id: filter) { await refresh() }
        .task { await openLinkedItem() }
        // A personal attach syncs later: read the list again once it has.
        .onChange(of: shell.workspace.sync.pending) { old, new in
            if new < old { Task { await shell.receiptInbox.linksChanged() } }
        }
        .confirmationDialog(
            "Discard this email?", isPresented: discardBinding, titleVisibility: .visible, presenting: discardingEmail
        ) { item in
            Button("Discard", role: .destructive) { Task { problem = await shell.receiptInbox.discard(item) } }
                .accessibilityIdentifier("receiptInbox.confirmDiscard")
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(verbatim: ReceiptInboxRules.discardMessage(item))
        }
        .sensoryFeedback(.impact(weight: .light), trigger: reopenedCount)
        .accessibilityIdentifier("screen.receiptInbox")
    }

    private func refresh() async {
        let receipts = shell.receiptInbox
        if receipts.email == nil { await receipts.refreshEmail() }
        if receipts.isEnabled { await receipts.refresh(filter.receipts) }
        if filter == .toReview {
            await shell.purchaseInbox.refresh()
        } else {
            await shell.purchaseInbox.refresh(.done)
        }
        if !shell.purchaseInbox.cardsLoaded { await shell.purchaseInbox.refreshCards() }
    }

    private var available: Bool { shell.receiptInbox.isAvailable || shell.purchaseInbox.isAvailable }

    private func list(ledger: Ledger, facts: [PurchaseFacts], inPane: Bool) -> some View {
        let receipts = shell.receiptInbox.list(filter.receipts)
        let home = ledger.currency.rawValue
        let empty = facts.isEmpty && receipts.isEmpty && isLoaded
        return List {
            Section {
                // The cards' large title over the list, on iPhone and beside the iPad's purchase alike.
                Text("Inbox")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(PennyColor.label)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 6)
                    .listRowSeparator(.hidden)
                Picker("Show", selection: $filter) {
                    Text("To review").tag(InboxFilter.toReview)
                    Text("Done").tag(InboxFilter.done)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("receiptInbox.filter")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
            if !available {
                Section {
                    StatusBanner(tone: .offline, title: "You're offline", message: InboxText.offline)
                        .accessibilityIdentifier("receiptInbox.offline")
                }
            }
            if attachment != nil {
                Section { AttachConfirmation(attachment: $attachment) }
            }
            if let problem {
                Section {
                    StatusBanner(tone: .error, title: "Something went wrong", message: problem) {
                        Button("Dismiss") { self.problem = nil }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: Metrics.minTouchTarget)
                    }
                    .accessibilityIdentifier("receiptInbox.error")
                }
            }
            if empty {
                Section { emptyState }
                    .listRowBackground(Color.clear)
            } else {
                if filter == .done {
                    donePurchases(facts, ledger: ledger)
                } else {
                    purchases(facts, home: home, inPane: inPane)
                }
                emails(receipts)
            }
        }
        .insetGroupedList()
        .background(PennyColor.background)
    }

    private var isLoaded: Bool {
        let receipts = shell.receiptInbox.load(filter.receipts)
        let purchases = shell.purchaseInbox.load(filter.purchases)
        return (receipts == .loaded || !shell.receiptInbox.isEnabled)
            && (purchases == .loaded || !shell.purchaseInbox.isSupported)
    }

    // MARK: Purchases

    @ViewBuilder
    private func purchases(_ facts: [PurchaseFacts], home: String, inPane: Bool) -> some View {
        let inbox = shell.purchaseInbox
        if case .failed(let message) = inbox.load(filter.purchases), facts.isEmpty {
            Section {
                StatusBanner(tone: .error, title: "Couldn't load your purchases", message: message) {
                    InlineActionButton("Try again") { Task { await inbox.refresh(filter.purchases) } }
                }
            }
        } else if !facts.isEmpty {
            Section {
                ForEach(facts) { fact in
                    Button {
                        sheet = .purchase(fact.item.id)
                    } label: {
                        PurchaseRow(
                            facts: fact, home: home, showsOutcome: filter == .done,
                            showsSources: PurchaseSourceText.showsSources(facts.map(\.item)), inPane: inPane)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(
                        inPane && sheet == .purchase(fact.item.id) ? PennyColor.tint.opacity(0.1) : PennyColor.surface
                    )
                    .disabled(filter == .done)
                    .swipeActions(edge: .trailing) {
                        if filter == .toReview {
                            Button("Discard", systemImage: "trash", role: .destructive) {
                                Task { problem = await shell.discardPurchase(fact, home: home) }
                            }
                            .disabled(!inbox.isAvailable)
                        }
                    }
                    .accessibilityAction(named: "Discard") {
                        Task { problem = await shell.discardPurchase(fact, home: home) }
                    }
                    .accessibilityIdentifier("inboxPurchase.\(fact.item.id)")
                }
                if inbox.hasMore(filter.purchases) {
                    Button("Show older") { Task { await inbox.loadMore(filter.purchases) } }
                        .frame(minHeight: Metrics.minTouchTarget)
                        .accessibilityIdentifier("inbox.purchasesMore")
                }
            } header: {
                HStack {
                    Text("Purchases").cardSectionHeader()
                    Spacer()
                    if filter == .toReview, facts.contains(where: { AddAllSheet.stays($0) == nil }) {
                        Button("Add all") { addingAll = true }
                            .font(.body.weight(.semibold))
                            .foregroundStyle(PennyColor.tintText)
                            .disabled(!inbox.isAvailable)
                            .accessibilityIdentifier("inbox.addAll")
                    }
                }
            } footer: {
                if filter == .toReview, !inPane, PurchaseSourceText.showsSources(facts.map(\.item)) {
                    Text(
                        "Each purchase shows where it came from: a Wallet or card app notification, or an Apple Pay tap."
                    )
                }
                if inbox.isFull {
                    Text("Your Inbox holds 1,000 purchases. New ones wait on this iPhone until you review some.")
                }
            }
        }
    }

    // MARK: Done

    /// `iphone-capture-added`: what was triaged, by day (Today, then Earlier), each saying where it
    /// went. Tapping one shows its entry, or puts a discarded one back in To review.
    @ViewBuilder
    private func donePurchases(_ facts: [PurchaseFacts], ledger: Ledger) -> some View {
        let inbox = shell.purchaseInbox
        let calendar = Calendar.current
        let now = shell.now()
        let today = facts.filter {
            calendar.isDate(PurchaseText.date($0.item.resolvedAt ?? $0.item.capturedAt), inSameDayAs: now)
        }
        let earlier = facts.filter { fact in !today.contains { $0.id == fact.id } }
        if case .failed(let message) = inbox.load(.done), facts.isEmpty {
            Section {
                StatusBanner(tone: .error, title: "Couldn't load your purchases", message: message) {
                    InlineActionButton("Try again") { Task { await inbox.refresh(.done) } }
                }
            }
        }
        ForEach([("Today", today), ("Earlier", earlier)].filter { !$0.1.isEmpty }, id: \.0) { group in
            Section {
                ForEach(group.1) { fact in
                    Button {
                        Task { await openDone(fact, ledger: ledger) }
                    } label: {
                        PurchaseDoneRow(facts: fact, ledger: ledger)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(PennyColor.surface)
                    .accessibilityIdentifier("inboxPurchase.\(fact.item.id)")
                }
                if group.0 == (earlier.isEmpty ? "Today" : "Earlier"), inbox.hasMore(.done) {
                    Button("Show older") { Task { await inbox.loadMore(.done) } }
                        .frame(minHeight: Metrics.minTouchTarget)
                        .accessibilityIdentifier("inbox.purchasesMore")
                }
            } header: {
                Text(group.0).cardSectionHeader()
            } footer: {
                if group.0 == (earlier.isEmpty ? "Today" : "Earlier") {
                    Text("Tap one to see its entry, or to put it back in To review.")
                }
            }
        }
    }

    /// A done purchase's entry (in Activity, or the household's expense), or, discarded, back to
    /// To review.
    private func openDone(_ fact: PurchaseFacts, ledger: Ledger) async {
        let item = fact.item
        if item.outcome == "discarded" || item.entryId == nil {
            reopenedCount += 1
            if let failure = await shell.purchaseInbox.reopen(item) { problem = failure }
            return
        }
        guard let entryId = item.entryId else { return }
        if let householdId = item.householdId {
            shell.navigate { $0.push(.householdExpense(householdID: householdId, expenseID: entryId)) }
        } else if ledger.entry(id: entryId) != nil {
            shell.navigate { $0.openEntry(id: entryId) }
        } else {
            problem = "This expense isn't in your entries anymore. It may have been deleted."
        }
    }

    // MARK: Emails

    @ViewBuilder
    private func emails(_ receipts: [WireReceiptInboxItem]) -> some View {
        let inbox = shell.receiptInbox
        switch inbox.load(filter.receipts) {
        case .failed(let message) where receipts.isEmpty:
            Section {
                StatusBanner(tone: .error, title: "Couldn't load your receipts", message: message) {
                    InlineActionButton("Try again") { Task { await inbox.refresh(filter.receipts) } }
                }
            }
        default:
            if !receipts.isEmpty {
                let attaching = attachingInboxItems(shell)
                CardSection("Emailed receipts") {
                    ForEach(receipts) { item in
                        Button {
                            selectedEmail = InboxSelection(id: item.id)
                        } label: {
                            EmailedReceiptRow(item: item, attaching: attaching.contains(item.id))
                        }
                        .buttonStyle(.plain)
                        .disabled(!inbox.isAvailable)
                        .swipeActions(edge: .trailing) {
                            Button("Discard", systemImage: "trash", role: .destructive) { discardingEmail = item }
                                .accessibilityIdentifier("receiptInbox.discard")
                        }
                        .accessibilityAction(named: "Discard") { discardingEmail = item }
                        .accessibilityIdentifier("inboxItem.\(item.id)")
                    }
                    if inbox.hasMore(filter.receipts) {
                        Button("Show older") { Task { await inbox.loadMore(filter.receipts) } }
                            .frame(minHeight: Metrics.minTouchTarget)
                            .accessibilityIdentifier("receiptInbox.more")
                    }
                }
            }
        }
    }

    // MARK: Empty

    /// `iphone-inbox-captured-empty`: nothing to review, and where purchases and receipts come from.
    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(PennyColor.tertiaryLabel)
                .accessibilityHidden(true)
            Text(filter == .toReview ? "Nothing to review" : "Nothing done lately")
                .font(.title2.weight(.bold))
                .foregroundStyle(PennyColor.label)
            Text(
                filter == .toReview
                    ? "Purchases you pay for with Apple Pay and receipts you email to Penny wait here until you add them."
                    : "Purchases and emails you handled in the last 30 days show here."
            )
            .font(.body)
            .foregroundStyle(PennyColor.secondaryLabel)
            .multilineTextAlignment(.center)
            if filter == .toReview {
                VStack(spacing: 4) {
                    Button("Set up Apple Pay capture") { shell.navigate { $0.openSettings(.shortcuts) } }
                        .accessibilityIdentifier("inbox.setUpCapture")
                    if shell.receiptInbox.isEnabled {
                        Button("Your receipt email address") { shell.navigate { $0.openSettings(.receiptEmail) } }
                            .accessibilityIdentifier("inbox.receiptEmail")
                    }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(PennyColor.tintText)
                .buttonStyle(.plain)
                .frame(minHeight: Metrics.minTouchTarget)
                .padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 80)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("receiptInbox.empty")
    }

    private var discardBinding: Binding<Bool> {
        Binding(get: { discardingEmail != nil }, set: { if !$0 { discardingEmail = nil } })
    }

    private func openLinkedItem() async {
        guard let openItemID, !openedFromLink else { return }
        openedFromLink = true
        if let item = await shell.receiptInbox.locate(openItemID) {
            if item.status == "attached" { filter = .done }
            selectedEmail = InboxSelection(id: item.id)
        } else if shell.receiptInbox.isAvailable {
            problem = InboxText.unavailable
        }
    }
}

/// An emailed receipt as the Inbox lists it (`iphone-inbox-captured`): a receipt tile, the
/// sender, when it arrived, and the subject with its number of files. Every value is plain text.
struct EmailedReceiptRow: View {
    @Environment(ShellModel.self) private var shell
    let item: WireReceiptInboxItem
    let attaching: Bool

    var body: some View {
        let now = shell.now()
        HStack(alignment: .top, spacing: 12) {
            CategoryIcon.neutral(symbol: "doc.text")
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: ReceiptInboxText.sender(item)).font(.headline).foregroundStyle(PennyColor.label)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: PurchaseText.listWhen(item.receivedAt, now: now)).font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel)
                }
                Text(verbatim: "\(ReceiptInboxText.subject(item)) · \(InboxText.files(item.files.count))")
                    .font(.subheadline)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .lineLimit(1)
                    .truncationMode(.middle)
                let extras = badges(now)
                if !extras.isEmpty {
                    HStack(spacing: 8) { ForEach(extras, id: \.self) { badge($0) } }
                }
            }
        }
        .padding(.vertical, 4)
        .frame(minHeight: Metrics.minTouchTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(InboxText.rowLabel(item, attaching: attaching, now: now))
        .accessibilityHint("Opens the email's receipts")
        .accessibilityAddTraits(.isButton)
    }

    private enum Badge: Hashable {
        case attaching, progress(String), unverified, expiry(String)
    }

    private func badges(_ now: Date) -> [Badge] {
        var list: [Badge] = []
        if attaching {
            list.append(.attaching)
        } else if let progress = ReceiptInboxRules.progress(item) {
            list.append(.progress(progress))
        }
        if !item.senderVerified { list.append(.unverified) }
        if let expiry = ReceiptInboxRules.expiryNotice(item, now: now) { list.append(.expiry(expiry)) }
        return list
    }

    @ViewBuilder
    private func badge(_ badge: Badge) -> some View {
        switch badge {
        case .attaching:
            Label("Attaching…", systemImage: "arrow.triangle.2.circlepath").font(.footnote)
                .foregroundStyle(PennyColor.pending)
        case .progress(let text):
            Text(verbatim: text).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
        case .unverified: UnverifiedBadge()
        case .expiry(let text):
            Text(verbatim: text).font(.footnote.weight(.semibold)).foregroundStyle(PennyColor.pending)
        }
    }
}

/// The iPhone's sheet over the Inbox: a purchase's sheet.
struct InboxSheet: View {
    @Environment(ShellModel.self) private var shell
    let selection: InboxSelectionItem
    let rates: PurchaseRates
    let close: () -> Void

    var body: some View {
        NavigationStack {
            WorkspaceContent { ledger in
                if case .purchase(let id) = selection, let item = shell.purchaseInbox.item(id: id),
                    let facts = shell.purchaseFacts([item], ledger: ledger, rates: rates).first
                {
                    PurchaseSheet(facts: facts, ledger: ledger, rates: rates, inPane: false, close: close)
                } else {
                    PennyStateView(
                        .unavailable, title: "This purchase isn't here anymore",
                        message: "It may have been handled on another device.")
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: close)
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("purchase.close")
                }
            }
            .navigationTitle("Purchase")
            .toolbarTitleDisplayModeInline()
            .pennySolidBars()
        }
        .presentationDetents([.large])
        .accessibilityIdentifier("screen.purchase")
    }
}

/// iPad (`ipad-inbox-captured`): the list with the chosen purchase beside it, when the column is
/// wide enough.
struct InboxColumns: View {
    @Environment(ShellModel.self) private var shell
    let list: AnyView
    @Binding var selection: InboxSelectionItem?
    let rates: PurchaseRates
    let listWidth: Double

    var body: some View {
        HStack(spacing: 0) {
            list.frame(width: listWidth)
            Divider().ignoresSafeArea()
            WorkspaceContent { ledger in
                if case .purchase(let id)? = selection, let item = shell.purchaseInbox.item(id: id),
                    !item.isDone, let facts = shell.purchaseFacts([item], ledger: ledger, rates: rates).first
                {
                    PurchaseSheet(facts: facts, ledger: ledger, rates: rates, inPane: true) { selection = nil }
                        .id(id)
                } else {
                    PennyStateView(
                        .empty, title: "Choose a purchase", message: "Its category, account and matches show here.")
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("inbox.detail")
        }
        .onAppear(perform: selectFirst)
        .onChange(of: shell.purchaseInbox.toReview.map(\.id)) { selectFirst() }
    }

    /// The first purchase to review, as the card shows one chosen.
    private func selectFirst() {
        if case .purchase(let id)? = selection, shell.purchaseInbox.toReview.contains(where: { $0.id == id }) { return }
        selection = shell.purchaseInbox.toReview.first.map { .purchase($0.id) }
    }

    static func isTwoColumn(width: Double) -> Bool { width >= SettingsColumns.minTwoColumnWidth }
    static func listWidth(for width: Double) -> Double { SettingsColumns.listWidth(for: width) }
}
