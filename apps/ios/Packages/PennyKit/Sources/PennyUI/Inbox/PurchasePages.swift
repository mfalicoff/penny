import Foundation
import Observation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The purchase sheet's two pages (MAZ-291): Split (`iphone-capture-split-shares`,
/// `-personal`, `-percent`, `-amounts`, `ipad-capture-split-*`) and "Receipt, repeat, trip"
/// (`iphone-capture-details`, `-repeat`, `-receipt-inbox`, `ipad-capture-details`). iPhone pushes
/// them inside the purchase sheet; iPad opens them as a form sheet over the Inbox.
enum PurchasePage: String, Identifiable, Hashable {
    case split, details
    var id: String { rawValue }
}

/// What the pages choose, kept while the purchase sheet is open: where it goes and how it's
/// split, and the receipt, repeat, trip and note.
@MainActor
@Observable
final class PurchasePagesModel {
    /// The household or shared trip it goes to; nil for Just me.
    var target: String?
    /// Just me's split, as the entry form's: All mine, Equally (a head count), Amount or Percent.
    var personalSplit: Money.SplitMode = .full
    var people = 2
    var personalInput = ""
    /// The shared expense for `target`, its shares typed in the currency the purchase was paid in
    /// (converted into the household's when it's saved).
    var shared: SharedExpenseFormModel?
    /// "1 EUR = 1.4612 CAD": the household's currency in the purchase's, for the footer.
    var householdRate: RateChoice?
    var loadingTarget = false

    var frequency: RecurrenceFrequency?
    var receipt: ReceiptReference?
    var tripId: String?
    var note = ""
    @ObservationIgnored var upload: ReceiptUploadModel?

    let item: WirePurchaseInboxItem

    init(item: WirePurchaseInboxItem) {
        self.item = item
    }

    var personalShareInput: String {
        switch personalSplit {
        case .full: ""
        case .equal: String(people)
        case .amount, .percent: personalInput
        }
    }

    var extras: PurchaseInboxRules.Extras {
        PurchaseInboxRules.Extras(
            split: personalSplit, shareInput: personalShareInput, frequency: frequency, receipt: receipt,
            tripId: tripId, note: note)
    }

    /// Just me's share, in the purchase's currency.
    var personalShare: Result<Int64, LedgerRuleError> {
        Result { () throws(LedgerRuleError) -> Int64 in
            try PurchaseInboxRules.personalShare(item, split: personalSplit, input: personalShareInput)
        }
    }

    // MARK: Shared, in the currency paid

    /// The shared draft as the page shows it: the purchase's amount in its own currency, so the
    /// shares read as paid ($21.67 of $54.18), whatever the household's currency.
    var paidDraft: SharedExpenseDraft? {
        guard var draft = shared?.draft else { return nil }
        draft.currency = item.currency
        draft.setPaidCurrency(nil)
        draft.amountText = SharedExpenseDraft.amountText(item.amount, currency: item.currency)
        return draft
    }

    var participants: [WireHouseholdMember] { shared?.participants ?? [] }

    var paidPreview: Result<[SharedShare], SharedExpenseDraft.Problem>? {
        paidDraft?.preview(participants: participants)
    }

    /// Your share, as paid.
    var paidViewerShare: Int64? {
        guard let me = shared?.viewerId, case .success(let shares)? = paidPreview else { return nil }
        return shares.first { $0.userId == me }?.amountCents ?? 0
    }

    func switchMode(_ mode: SharedSplitMode) {
        guard var draft = paidDraft, let shared else { return }
        draft.switchMode(mode, participants: participants)
        shared.draft.mode = draft.mode
        shared.draft.exactTexts = draft.exactTexts
        shared.draft.percentTexts = draft.percentTexts
    }

    /// Whether Done can close the page: Just me's split works, or the shares add up.
    var isValid: Bool {
        if target == nil { return (try? personalShare.get()) != nil }
        guard shared != nil, case .success? = paidPreview else { return false }
        return shared?.draft.totalCents != nil
    }

    /// Before saving: amounts typed as paid become amounts in the household's currency, adding up
    /// to the expense's total there.
    func prepareSharedForSave() {
        guard let shared, shared.draft.mode == .exact, case .success(let shares)? = paidPreview,
            let householdTotal = shared.draft.totalCents
        else { return }
        let paid = Dictionary(uniqueKeysWithValues: shares.map { ($0.userId, $0.amountCents) })
        let converted = PurchaseInboxRules.householdShares(
            paid, paidTotal: item.amount, householdTotal: householdTotal)
        let currency = shared.draft.currency
        shared.draft.exactTexts = converted.mapValues { SharedExpenseDraft.amountText($0, currency: currency) }
    }

    /// After a save was refused: the typed amounts come back as paid.
    func restorePaidShares(_ paid: [String: String]) {
        shared?.draft.exactTexts = paid
    }
}

// MARK: Split

struct PurchaseSplitPage: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Bindable var pages: PurchasePagesModel
    let household: (String) -> WireHousehold?
    let households: [WireHousehold]
    let subtitle: String
    let twoColumn: Bool
    let choose: (String?) -> Void
    let done: () -> Void
    @FocusState private var focused: String?

    private var item: WirePurchaseInboxItem { pages.item }

    var body: some View {
        ScrollView {
            Group {
                if twoColumn {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 18) {
                            addTo; paidBy
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        VStack(alignment: .leading, spacing: 18) { splitSection }
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        addTo; paidBy; splitSection
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.2), value: pages.target)
            // A tap outside a share closes the keyboard.
            .contentShape(Rectangle())
            .onTapGesture { focused = nil }
        }
        .background(PennyColor.background)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Split")
        .navigationSubtitle(subtitle)
        .toolbarTitleDisplayModeInline()
        .navigationBarBackButtonHidden(twoColumn)
        .toolbar {
            if twoColumn {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.left") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("purchaseSplit.back")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { done() }
                    .buttonStyle(.borderedProminent)
                    .tint(PennyColor.tint)
                    .disabled(!pages.isValid)
                    .accessibilityIdentifier("purchaseSplit.done")
            }
        }
        .pennySolidBars()
        .sensoryFeedback(.selection, trigger: pages.target)
        .sensoryFeedback(.selection, trigger: pages.shared?.draft.payerId)
        .sensoryFeedback(.selection, trigger: pages.people)
        .accessibilityIdentifier("screen.purchaseSplit")
    }

    // MARK: Add to

    private var addTo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add to").cardSectionHeader().padding(.horizontal, 4)
            DetailCard {
                PurchaseChoiceRow(
                    symbol: "person.badge.plus", title: "Just me", detail: "Only in your spending",
                    selected: pages.target == nil
                ) { choose(nil) }
                .accessibilityIdentifier("purchaseSplit.justMe")
                ForEach(households, id: \.id) { target in
                    PurchaseChoiceRow(
                        symbol: target.trip == nil ? "person.2" : "airplane", title: target.name,
                        detail: PurchaseSplitText.targetDetail(target, people: shell.households.model(for: target.id)),
                        selected: pages.target == target.id
                    ) { choose(target.id) }
                    .accessibilityIdentifier("purchaseSplit.household.\(target.id)")
                }
            }
        }
    }

    // MARK: Paid by

    @ViewBuilder private var paidBy: some View {
        if let shared = pages.shared, pages.target != nil {
            let people = shared.household.people
            VStack(alignment: .leading, spacing: 8) {
                Text("Paid by").cardSectionHeader().padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(pages.participants) { member in
                            let chosen = shared.draft.payerId == member.userId
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    shared.draft.choosePayer(member.userId, viewerId: shared.viewerId)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Monogram(face: people.face(member.userId))
                                    Text(member.userId == shared.viewerId ? "You" : people.name(member.userId))
                                        .lineLimit(1)
                                }
                                .font(.body.weight(.semibold))
                                .padding(.leading, 4)
                                .padding(.trailing, 14)
                                .frame(minHeight: Metrics.minTouchTarget)
                                .foregroundStyle(chosen ? PennyColor.surface : PennyColor.label)
                                .background(chosen ? PennyColor.label : PennyColor.fill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                            .accessibilityLabel("Paid by \(people.name(member.userId))")
                            .accessibilityIdentifier("purchaseSplit.paidBy.\(member.userId)")
                        }
                    }
                }
                .scrollClipDisabled()
            }
        } else if pages.loadingTarget {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    // MARK: Split

    @ViewBuilder private var splitSection: some View {
        if pages.target == nil {
            personalSplit
        } else if let shared = pages.shared {
            sharedSplit(shared)
        }
    }

    @ViewBuilder private var personalSplit: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Split").cardSectionHeader().padding(.horizontal, 4)
            Picker("Split", selection: $pages.personalSplit.animation(.snappy(duration: 0.2))) {
                Text("All mine").tag(Money.SplitMode.full)
                Text("Equally").tag(Money.SplitMode.equal)
                Text("Amount").tag(Money.SplitMode.amount)
                Text("Percent").tag(Money.SplitMode.percent)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityIdentifier("purchaseSplit.personalMode")
        }
        switch pages.personalSplit {
        case .full: EmptyView()
        case .equal:
            HStack {
                Text("People, including you")
                Spacer(minLength: 8)
                PeopleCounter(count: $pages.people)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .accessibilityIdentifier("purchaseSplit.people")
        case .amount, .percent:
            HStack {
                Text(pages.personalSplit == .amount ? "Your share" : "Your percentage")
                Spacer()
                TextField(
                    pages.personalSplit == .amount
                        ? AmountInput.placeholder(minorUnits: Currencies.info(item.currency)?.minorUnits ?? 2) : "50",
                    text: $pages.personalInput
                )
                .decimalEntry()
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold).monospacedDigit())
                .focused($focused, equals: "personal")
                .accessibilityIdentifier("purchaseSplit.personalInput")
                if pages.personalSplit == .percent { Text("%") }
            }
            .padding(16)
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        switch pages.personalShare {
        case .success(let share):
            yourShare(share, currency: item.currency)
            footnote(PurchaseSplitText.personalNote(pages, share: share))
        case .failure(let error):
            yourShare(nil, currency: item.currency)
            Text(error.message).font(.footnote).foregroundStyle(PennyColor.danger).padding(.horizontal, 4)
                .accessibilityIdentifier("purchaseSplit.error")
        }
    }

    @ViewBuilder
    private func sharedSplit(_ shared: SharedExpenseFormModel) -> some View {
        let mode = shared.draft.mode
        let preview = pages.paidPreview
        VStack(alignment: .leading, spacing: 8) {
            Text("Split").cardSectionHeader().padding(.horizontal, 4)
            Picker(
                "Split",
                selection: Binding(get: { shared.draft.mode }, set: { pages.switchMode($0) })
            ) {
                Text("Equally").tag(SharedSplitMode.equal)
                Text("Amounts").tag(SharedSplitMode.exact)
                Text("Percent").tag(SharedSplitMode.percent)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityIdentifier("purchaseSplit.mode")
        }
        DetailCard {
            ForEach(pages.participants) { member in
                shareRow(member, shared: shared, preview: preview)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("purchaseSplit.member.\(member.userId)")
            }
        }
        if mode != .equal { addsUp(preview, mode: mode) }
        if mode == .equal || (try? preview?.get()) != nil {
            yourShare(pages.paidViewerShare, currency: item.currency)
        }
        if case .success? = preview, let household = shared.household.household {
            footnote(PurchaseSplitText.sharedNote(pages, shared: shared, household: household))
        } else if shared.draft.totalCents == nil, let household = shared.household.household {
            footnote(PurchaseSplitText.noRate(item, household: household))
        }
        if let failure = shared.failure {
            Text(failure.message).font(.footnote).foregroundStyle(PennyColor.danger).padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func shareRow(
        _ member: WireHouseholdMember, shared: SharedExpenseFormModel,
        preview: Result<[SharedShare], SharedExpenseDraft.Problem>?
    ) -> some View {
        let people = shared.household.people
        let share = (try? preview?.get())?.first { $0.userId == member.userId }?.amountCents
        let money = share.map { MoneyFormat.amount($0, currency: item.currency) }
        HStack(spacing: 12) {
            Monogram(face: people.face(member.userId))
            Text(member.userId == shared.viewerId ? "You" : people.name(member.userId)).lineLimit(1)
            Spacer(minLength: 8)
            switch shared.draft.mode {
            case .equal:
                Text(money ?? "—").font(.body.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
            case .exact:
                shareField(
                    text: Binding(
                        get: { shared.draft.exactTexts[member.userId] ?? "" },
                        set: { shared.draft.exactTexts[member.userId] = $0 }),
                    id: member.userId, prefix: CurrencyText.symbol(item.currency, home: item.currency),
                    suffix: nil, width: 120,
                    label: "\(people.name(member.userId))'s share")
            case .percent:
                shareField(
                    text: Binding(
                        get: { shared.draft.percentTexts[member.userId] ?? "" },
                        set: { shared.draft.percentTexts[member.userId] = $0 }),
                    id: member.userId, prefix: nil, suffix: "%", width: 92,
                    label: "\(people.name(member.userId))'s percentage")
                Text(money ?? "")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .frame(minWidth: 72, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }

    private func shareField(
        text: Binding<String>, id: String, prefix: String?, suffix: String?, width: Double, label: String
    ) -> some View {
        HStack(spacing: 2) {
            if let prefix { Text(prefix) }
            TextField("0", text: text)
                .decimalEntry()
                .multilineTextAlignment(.trailing)
                .focused($focused, equals: id)
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityIdentifier("purchaseSplit.field.\(id)")
            if let suffix { Text(suffix).foregroundStyle(PennyColor.secondaryLabel) }
        }
        .font(.body.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 12)
        .frame(minWidth: width, minHeight: 40, alignment: .trailing)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if focused == id {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(PennyColor.tint, lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = id }
    }

    /// "Shares · $50.00 of $54.18" with the "$4.18 left to assign" banner, or, on iPad, the
    /// passing state "$54.18 of $54.18 ✓ Adds up".
    @ViewBuilder
    private func addsUp(_ preview: Result<[SharedShare], SharedExpenseDraft.Problem>?, mode: SharedSplitMode)
        -> some View
    {
        let state = PurchaseSplitText.sum(pages, mode: mode)
        if case .failure(let problem)? = preview, let state, let left = PurchaseSplitText.left(problem, item: item) {
            HStack {
                Text("Shares")
                Spacer()
                Text(state).monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.horizontal, 16)
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                Text(left).font(.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(PennyColor.danger)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                PennyColor.danger.opacity(0.12),
                in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("purchaseSplit.leftToAssign")
            .transition(.opacity.combined(with: .move(edge: .top)))
            footnote(PurchaseSplitText.mustAddUp(item, mode: mode, button: twoColumn ? "Done" : "Done"))
        } else if twoColumn, case .success? = preview, let state {
            HStack {
                Text(state).monospacedDigit().foregroundStyle(PennyColor.secondaryLabel)
                Spacer()
                Label("Adds up", systemImage: "checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(PennyColor.income)
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("purchaseSplit.addsUp")
        }
    }

    private func yourShare(_ share: Int64?, currency: String) -> some View {
        HStack {
            Text(
                "Your share \(Text("· in your spending").font(.subheadline).foregroundStyle(PennyColor.secondaryLabel))"
            )
            Spacer()
            Text(share.map { MoneyFormat.amount($0, currency: currency) } ?? "—")
                .font(.title2.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy, value: share)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("purchaseSplit.yourShare")
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
            .accessibilityIdentifier("purchaseSplit.note")
    }
}

/// A choice in a list (Just me, a household, a trip; No trip, a trip): its tile, its name and
/// what it is, and a checkmark when chosen.
struct PurchaseChoiceRow: View {
    let symbol: String
    let title: String
    let detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                DetailTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).foregroundStyle(PennyColor.label)
                    if let detail {
                        Text(verbatim: detail).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                Spacer(minLength: 12)
                if selected {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(PennyColor.tint)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The Split page's words.
enum PurchaseSplitText {
    /// Households first, then shared trips, as the cards list them; each kept in the server's order.
    static func ordered(_ households: [WireHousehold]) -> [WireHousehold] {
        households.filter { $0.trip == nil } + households.filter { $0.trip != nil }
    }

    /// "Household · You and Jo · CAD", "Shared trip · Nov 12–19 · 4 people · EUR".
    @MainActor
    static func targetDetail(_ household: WireHousehold, people model: HouseholdModel?) -> String {
        if let trip = household.trip {
            let people = household.memberCount == 1 ? "1 person" : "\(household.memberCount) people"
            return "Shared trip · \(PurchaseText.tripDates(trip)) · \(people) · \(household.currency)"
        }
        let who: String
        if let model, model.detail != nil {
            let others = model.people.current.filter { $0.userId != model.people.meId }
                .map { model.people.name($0.userId) }
            who = others.isEmpty ? "Just you" : "You and \(ListFormatter.localizedString(byJoining: others))"
        } else {
            who = household.memberCount == 2 ? "You and 1 other" : "You and \(household.memberCount - 1) others"
        }
        return "Household · \(who) · \(household.currency)"
    }

    /// Under Just me: what counts toward your spending.
    @MainActor
    static func personalNote(_ pages: PurchasePagesModel, share: Int64) -> String {
        let total = MoneyFormat.amount(pages.item.amount, currency: pages.item.currency)
        switch pages.personalSplit {
        case .full: return "All of it counts toward your spending."
        case .equal:
            return "Split \(pages.people) ways with people outside Penny. Only your share counts toward your "
                + "spending; the \(total) total stays on the entry."
        case .amount, .percent:
            return "Only your share counts toward your spending; the \(total) total stays on the entry."
        }
    }

    /// "Shares · $50.00 of $54.18", "80% of 100%".
    @MainActor
    static func sum(_ pages: PurchasePagesModel, mode: SharedSplitMode) -> String? {
        guard let draft = pages.paidDraft else { return nil }
        let ids = pages.participants.map(\.userId)
        switch mode {
        case .equal: return nil
        case .exact:
            var sum: Int64 = 0
            for id in ids {
                let text = (draft.exactTexts[id] ?? "").trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard let cents = try? Currencies.parseAmount(text, currency: pages.item.currency) else { return nil }
                sum += cents
            }
            return
                "\(MoneyFormat.amount(sum, currency: pages.item.currency)) of \(MoneyFormat.amount(pages.item.amount, currency: pages.item.currency))"
        case .percent:
            var sum: Int64 = 0
            for id in ids {
                let text = (draft.percentTexts[id] ?? "").trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard let points = HouseholdSplit.basisPoints(text) else { return nil }
                sum += points
            }
            return "\(HouseholdSplit.percentText(sum))% of 100%"
        }
    }

    /// "$4.18 left to assign", "$1.00 too much", "20% left to assign".
    static func left(_ problem: SharedExpenseDraft.Problem, item: WirePurchaseInboxItem) -> String? {
        switch problem {
        case .exactRemaining(let left) where left > 0:
            "\(MoneyFormat.amount(left, currency: item.currency)) left to assign"
        case .exactRemaining(let left): "\(MoneyFormat.amount(-left, currency: item.currency)) too much"
        case .percentRemaining(let left) where left > 0: "\(HouseholdSplit.percentText(left))% left to assign"
        case .percentRemaining(let left): "\(HouseholdSplit.percentText(-left))% too much"
        default: nil
        }
    }

    static func mustAddUp(_ item: WirePurchaseInboxItem, mode: SharedSplitMode, button: String) -> String {
        mode == .percent
            ? "The percentages have to add up to 100%. \(button) stays off until they do."
            : "The shares have to add up to \(MoneyFormat.amount(item.amount, currency: item.currency)). \(button) stays off until they do."
    }

    static func noRate(_ item: WirePurchaseInboxItem, household: WireHousehold) -> String {
        "Penny has no \(item.currency) to \(household.currency) rate for this day yet, so it can't be added to "
            + "\(household.name). Try again when you're online, or add it just for you."
    }

    /// The footer under a shared split: who owes whom, and, in another currency, what it counts as
    /// in the household's balances.
    @MainActor
    static func sharedNote(_ pages: PurchasePagesModel, shared: SharedExpenseFormModel, household: WireHousehold)
        -> String
    {
        let item = pages.item
        let people = shared.household.people
        let me = shared.viewerId
        let payer = shared.draft.payerId
        let others = pages.participants.filter { $0.userId != me }
        let foreign = household.currency != item.currency
        // What's owed, in the household's currency when it differs (balances are kept in it).
        let householdShares = (try? shared.draft.preview(participants: pages.participants).get()) ?? []
        let paidShares = (try? pages.paidPreview?.get()) ?? []
        let shares = foreign ? householdShares : paidShares
        let currency = foreign ? household.currency : item.currency
        func share(_ id: String?) -> Int64 { shares.first { $0.userId == id }?.amountCents ?? 0 }
        func money(_ amount: Int64) -> String { MoneyFormat.amount(amount, currency: currency) }
        var owes: String?
        if payer == me {
            let owing = others.filter { share($0.userId) > 0 }
            let owed = owing.reduce(Int64(0)) { $0 + share($1.userId) }
            if owing.count == 1 {
                owes = "\(people.name(owing[0].userId)) owes you \(money(owed))"
            } else if owing.count > 1 {
                let names = ListFormatter.localizedString(byJoining: owing.map { people.name($0.userId) })
                owes = "\(names) owe you \(money(owed)) between them"
            }
        } else if share(me) > 0 {
            owes = "You owe \(people.name(payer)) \(money(share(me)))"
        }
        if foreign, let total = shared.draft.totalCents {
            var sentence =
                "Recorded in \(item.currency), as you paid. In \(household.name)'s balances it counts as "
                + MoneyFormat.amount(total, currency: household.currency)
            if let rate = pages.householdRate {
                sentence +=
                    " (\(CurrencyText.rateLine(household.currency, rate: rate.rate, home: item.currency))"
                    + (rate.date.map { ", \(CurrencyText.day($0)))" } ?? ")")
            }
            if let owes {
                let lowered = owes.hasPrefix("You owe") ? "you owe" + owes.dropFirst("You owe".count) : owes
                return "\(sentence), so \(lowered)."
            }
            return "\(sentence)."
        }
        let everyone = others.count == 1 ? "both of you" : "everyone in it"
        let added = "The expense is added to \(household.name) for \(everyone)."
        guard let owes else { return added }
        return "\(owes). \(added)"
    }
}
