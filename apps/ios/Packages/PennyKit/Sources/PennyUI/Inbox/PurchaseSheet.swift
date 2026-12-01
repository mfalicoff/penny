import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// One purchase (MAZ-291): `iphone-capture-add` (Add, prefilled with the suggested category, the
/// card's account and the day's rate), `iphone-capture-split` (into a household or shared trip)
/// and `iphone-capture-match` (an emailed receipt or an entry that looks like the same purchase,
/// shown first when there is one). A sheet over the Inbox on iPhone, the pane beside the list on
/// iPad (`ipad-inbox-captured`).
struct PurchaseSheet: View {
    @Environment(ShellModel.self) private var shell
    let facts: PurchaseFacts
    let ledger: Ledger
    let rates: PurchaseRates
    /// Beside the iPad list: Discard and Add sit side by side.
    let inPane: Bool
    let close: () -> Void

    enum Mode { case match, add, split }
    enum Overlay: String, Identifiable {
        case category, account, date, rate
        var id: String { rawValue }
    }

    @State private var mode: Mode
    @State private var title: String
    @State private var categoryId: String
    @State private var accountId: String?
    @State private var dateText: String
    /// Split and "Receipt, repeat, trip": what they chose.
    @State private var pages: PurchasePagesModel
    @State private var page: PurchasePage?
    @State private var overlay: Overlay?
    @State private var rateText = ""
    @State private var working = false
    @State private var problem: String?

    init(facts: PurchaseFacts, ledger: Ledger, rates: PurchaseRates, inPane: Bool, close: @escaping () -> Void) {
        self.facts = facts
        self.ledger = ledger
        self.rates = rates
        self.inPane = inPane
        self.close = close
        _mode = State(initialValue: facts.matches.isEmpty ? .add : .match)
        _title = State(initialValue: facts.item.merchant)
        _categoryId = State(
            initialValue: facts.suggestion?.category.id ?? ledger.categoriesByUse(.expense).first?.id ?? "")
        _accountId = State(initialValue: facts.account?.id)
        _dateText = State(initialValue: PurchaseInboxRules.day(facts.item.capturedAt).description)
        _pages = State(initialValue: PurchasePagesModel(item: facts.item))
    }

    private var split: SharedExpenseFormModel? { pages.target == nil ? nil : pages.shared }
    private var householdId: String? { pages.target }

    private var item: WirePurchaseInboxItem { facts.item }
    private var home: String { ledger.currency.rawValue }
    private var available: Bool { shell.purchaseInbox.isAvailable }
    private var date: CalendarDate { CalendarDate(dateText) ?? PurchaseInboxRules.day(item.capturedAt) }
    private var category: LedgerCategory? { ledger.category(id: categoryId) }
    private var rate: RateChoice? { item.currency == home ? nil : rates.rate(for: item, home: home) }
    private var homeAmount: Int64? { PurchaseInboxRules.homeAmount(item, home: home, rate: rate?.rate) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                if !available {
                    StatusBanner(tone: .offline, title: "You're offline", message: PurchaseText.offline)
                }
                if let problem {
                    StatusBanner(tone: .error, title: "Not added", message: problem)
                        .accessibilityIdentifier("purchase.error")
                }
                switch mode {
                case .match:
                    matchContent
                    sources
                case .add: addContent
                case .split:
                    splitContent
                    sources
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(PennyColor.background)
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $overlay) { overlay in
            sheet(overlay).environment(shell)
        }
        .modifier(
            PurchasePagePresentation(page: $page, inPane: inPane) { page in
                pageView(page)
            }
        )
        // The households Split offers; the Shared tab may not have read them yet.
        .task {
            if pages.upload == nil {
                let pages = pages
                pages.upload = ReceiptUploadModel(transfers: shell.receipts) { pages.receipt = $0 }
            }
            if shell.households.isAvailable, shell.households.load == .idle { await shell.households.refresh() }
        }
    }

    // MARK: Pages

    private var pageSubtitle: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\(name.isEmpty ? item.merchant : name) · \(PurchaseText.paid(item, home: home))"
    }

    @ViewBuilder
    private func pageView(_ page: PurchasePage) -> some View {
        switch page {
        case .split:
            PurchaseSplitPage(
                pages: pages, household: { id in shell.households.households.first { $0.id == id } },
                households: shell.households.isAvailable ? PurchaseSplitText.ordered(shell.households.households) : [],
                subtitle: pageSubtitle, twoColumn: inPane, choose: choose
            ) {
                self.page = nil
                mode = pages.target == nil ? .add : .split
            }
        case .details:
            PurchaseDetailsPage(
                pages: pages, ledger: ledger, title: title, date: date, subtitle: pageSubtitle, twoColumn: inPane
            ) {
                self.page = nil
            }
        }
    }

    /// "Just me", "Split 3 ways", "Your share $10.00".
    private var personalSplitValue: String {
        switch pages.personalSplit {
        case .full: return "Just me"
        case .equal: return "Split \(pages.people) ways"
        case .amount, .percent:
            guard case .success(let share) = pages.personalShare else { return "Just me" }
            return "Yours \(MoneyFormat.amount(share, currency: item.currency))"
        }
    }

    /// "Receipt · Weekly · Montréal weekend · Note".
    private var detailsValue: String? {
        var parts: [String] = []
        if pages.receipt != nil { parts.append("Receipt") }
        if let frequency = pages.frequency { parts.append(SharedFormText.frequency(frequency)) }
        if let trip = pages.tripId.flatMap({ ledger.trip(id: $0) }) { parts.append(trip.name) }
        if !pages.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append("Note") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: Hero

    private var hero: some View {
        VStack(spacing: 6) {
            Text(verbatim: item.merchant)
                .font(.title3.weight(.semibold))
                .foregroundStyle(PennyColor.secondaryLabel)
                .lineLimit(1)
            heroAmount
            if item.currency != home, let homeAmount {
                Text("≈ \(MoneyFormat.amount(homeAmount, currency: home)) \(home)")
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .foregroundStyle(PennyColor.label)
            }
            let sources = PurchaseSources.sources(of: item)
            Label {
                Text(
                    verbatim: sources.count > 1
                        ? PurchaseSourceText.mergedCaption(item, now: shell.now())
                        : PurchaseText.source(item, now: shell.now()))
            } icon: {
                Image(
                    systemName: sources.count > 1
                        ? "arrow.triangle.branch" : PurchaseSourceText.symbol(sources[0].source))
            }
            .font(.subheadline)
            .foregroundStyle(PennyColor.secondaryLabel)
            .lineLimit(2)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("purchase.hero")
    }

    private var heroAmount: some View {
        let text = PurchaseText.paid(item, home: home)
        let symbol = CurrencyText.symbol(item.currency, home: home)
        let split = text.hasPrefix(symbol) ? (symbol, String(text.dropFirst(symbol.count))) : ("", text)
        return Text("\(Text(split.0).foregroundStyle(PennyColor.tertiaryLabel))\(Text(split.1))")
            .font(.system(size: 60, weight: .bold).monospacedDigit())
            .foregroundStyle(PennyColor.label)
            .minimumScaleFactor(0.5)
            .lineLimit(1)
            .accessibilityLabel(text)
    }

    // MARK: Add

    @ViewBuilder private var addContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Category").cardSectionHeader()
                Spacer(minLength: 8)
                if let reason = PurchaseText.suggestionReason(facts.suggestion, merchant: item.merchant),
                    facts.suggestion?.category.id == categoryId
                {
                    Text(verbatim: reason).font(.footnote).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                }
            }
            .padding(.horizontal, 4)
            EntryCategoryChips(kind: .expense, selection: $categoryId, ledger: ledger, wraps: inPane) {
                overlay = .category
            }
        }
        DetailCard {
            DetailRow(symbol: "square.and.pencil", title: "Title") {
                TextField("Title", text: $title)
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .accessibilityIdentifier("purchase.title")
            }
            DetailButtonRow(symbol: "calendar", title: "Date", value: dayText(date)) {
                overlay = .date
            }
            .accessibilityIdentifier("purchase.date")
            accountRow
            if item.currency != home { rateRow }
            DetailButtonRow(symbol: "person.2", title: "Split", value: personalSplitValue) {
                page = .split
            }
            .accessibilityIdentifier("purchase.split")
            DetailButtonRow(symbol: "ellipsis", title: "Receipt, repeat, trip", value: detailsValue) {
                page = .details
            }
            .accessibilityIdentifier("purchase.details")
        }
        sources
        actions(primary: "Add expense", symbol: "plus") { await add() }
    }

    /// A merged purchase's reports, with Split into two (MAZ-297).
    @ViewBuilder private var sources: some View {
        if PurchaseSources.sources(of: item).count > 1 {
            PurchaseSourcesSection(item: item, inPane: inPane) {
                // The sheet stays on the first report's purchase, which keeps its id.
                problem = await shell.purchaseInbox.split(item)
            }
        }
    }

    private var accountRow: some View {
        let account = accountId.flatMap { ledger.account(id: $0) }
        let fromCard = account != nil && account?.id == facts.account?.id ? item.card : nil
        return DetailButtonRow(
            symbol: "creditcard", title: "Account", value: account?.name ?? "None",
            caption: fromCard.map { "From your \($0) card" }
        ) {
            overlay = .account
        }
        .accessibilityIdentifier("purchase.account")
    }

    private var rateRow: some View {
        DetailButtonRow(
            symbol: "arrow.left.arrow.right", title: "Rate",
            value: rate.map { CurrencyText.rateLine(item.currency, rate: $0.rate, home: home) } ?? "Enter a rate",
            caption: rate.map { choice in
                choice.status == .edited
                    ? "Entered by you" : CurrencyText.source(rates.source(for: item), date: choice.date)
            }
        ) {
            rateText = rate?.rate ?? ""
            overlay = .rate
        }
        .accessibilityIdentifier("purchase.rate")
    }

    /// The bottom buttons: the mode's primary action, then Discard (side by side on iPad).
    @ViewBuilder
    private func actions(primary: String, symbol: String, run: @escaping () async -> Void) -> some View {
        let primaryButton = PennyButton(primary, systemImage: symbol) {
            Task { await perform(run) }
        }
        .disabled(working || !available)
        .accessibilityIdentifier("purchase.add")
        let discard = Button(role: .destructive) {
            Task { await perform(discardPurchase) }
        } label: {
            Label("Discard", systemImage: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(PennyColor.danger)
                .frame(minHeight: Metrics.minTouchTarget)
                .padding(.horizontal, 12)
        }
        .buttonStyle(.plain)
        .disabled(working || !available)
        .accessibilityIdentifier("purchase.discard")
        if inPane {
            HStack(spacing: 16) {
                discard
                primaryButton
            }
        } else {
            VStack(spacing: 8) {
                primaryButton
                discard.frame(maxWidth: .infinity)
            }
        }
    }

    private func perform(_ run: () async -> Void) async {
        working = true
        defer { working = false }
        problem = nil
        await run()
    }

    private func add() async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            problem = "Add a name for this expense."
            return
        }
        guard category != nil else {
            problem = LedgerRuleError.chooseCategory.message
            return
        }
        if let failure = await shell.addPurchase(
            item, title: trimmed, categoryId: categoryId, accountId: accountId, date: date, rate: rate,
            extras: pages.extras)
        {
            problem = failure
        } else {
            close()
        }
    }

    private func discardPurchase() async {
        if let failure = await shell.discardPurchase(facts, home: home) {
            problem = failure
        } else {
            close()
        }
    }

    // MARK: Split

    /// `iphone-capture-split`: where it goes, then Paid by, Split and your share; each opens the
    /// Split page.
    @ViewBuilder private var splitContent: some View {
        DetailCard {
            DetailButtonRow(
                tile: AnyView(
                    CategoryIcon(
                        symbol: EntryText.tileSymbol(.expense, category: category),
                        color: EntryText.tileColor(.expense, category: category, id: categoryId), size: 30)),
                title: "Category", value: category?.name ?? "Choose"
            ) {
                overlay = .category
            }
            .accessibilityIdentifier("purchase.category")
            accountRow
        }
        let households = PurchaseSplitText.ordered(shell.households.households)
        VStack(alignment: .leading, spacing: 8) {
            Text("Split with").cardSectionHeader().padding(.horizontal, 4)
            DetailCard {
                PurchaseChoiceRow(
                    symbol: "person.badge.plus", title: "Just me", detail: nil, selected: householdId == nil
                ) {
                    choose(nil)
                    mode = .add
                }
                .accessibilityIdentifier("purchaseSplit.justMe")
                ForEach(households, id: \.id) { target in
                    PurchaseChoiceRow(
                        symbol: target.trip == nil ? "person.2" : "airplane",
                        title: target.name, detail: targetDetail(target),
                        selected: householdId == target.id
                    ) {
                        choose(target.id)
                    }
                    .accessibilityIdentifier("purchaseSplit.household.\(target.id)")
                }
            }
        }
        if let split, let household = split.household.household {
            splitDetails(split, household: household)
        } else if householdId != nil {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private func targetDetail(_ household: WireHousehold) -> String? {
        if let trip = household.trip {
            let people = household.memberCount == 1 ? "1 person" : "\(household.memberCount) people"
            return "\(PurchaseText.tripDates(trip)) · \(people)"
        }
        guard let model = shell.households.model(for: household.id), model.detail != nil else {
            return household.memberCount == 2 ? "You and 1 other" : "You and \(household.memberCount - 1) others"
        }
        let others = model.people.current.filter { $0.userId != model.people.meId }.map { model.people.name($0.userId) }
        return others.isEmpty ? "Just you" : "You and \(ListFormatter.localizedString(byJoining: others))"
    }

    @ViewBuilder
    private func splitDetails(_ split: SharedExpenseFormModel, household: WireHousehold) -> some View {
        let people = split.household.people
        VStack(alignment: .leading, spacing: 8) {
            Text("In \(household.name)").cardSectionHeader().padding(.horizontal, 4)
            DetailCard(dividerInset: 16) {
                DetailButtonRow(
                    title: "Paid by",
                    value: split.draft.payerId == people.meId ? "You" : people.name(split.draft.payerId)
                ) {
                    page = .split
                }
                .accessibilityIdentifier("purchaseSplit.payer")
                DetailButtonRow(title: "Split", value: PurchaseSheetText.method(split.draft.mode)) {
                    page = .split
                }
                .accessibilityIdentifier("purchaseSplit.method")
                DetailRow(title: "Your share") {
                    if let share = pages.paidViewerShare {
                        Text(MoneyFormat.amount(share, currency: item.currency))
                            .font(.body.weight(.bold).monospacedDigit())
                    }
                }
                .accessibilityIdentifier("purchaseSplit.share")
            }
            if case .success? = pages.paidPreview {
                Text(PurchaseSplitText.sharedNote(pages, shared: split, household: household))
                    .font(.footnote).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
            } else if split.draft.totalCents == nil {
                Text(PurchaseSplitText.noRate(item, household: household))
                    .font(.footnote).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
            }
            if let problem = split.problem {
                Text(problem.message(money: { MoneyFormat.amount($0, currency: household.currency) }))
                    .font(.footnote).foregroundStyle(PennyColor.danger)
            } else if let failure = split.failure {
                Text(failure.message).font(.footnote).foregroundStyle(PennyColor.danger)
            }
        }
        PennyButton("Add to \(household.name)", systemImage: "person.2") {
            Task { await perform { await addShared(split, household: household) } }
        }
        .disabled(working || !available || split.isSaving || !pages.isValid)
        .accessibilityIdentifier("purchaseSplit.add")
    }

    /// Where the purchase goes (nil: Just me). A household's shared expense starts paid by you,
    /// split equally, in the purchase's currency: in a household with another currency it's
    /// converted at the purchase day's rate (contract 2.6.0), with the amount as paid and the rate
    /// kept on the expense. A rate typed in this sheet applies when the household uses the
    /// ledger's currency and the server has none.
    private func choose(_ id: String?) {
        withAnimation(.snappy(duration: 0.2)) { pages.target = id }
        guard let id, let model = shell.households.model(for: id) else {
            pages.shared = nil
            pages.householdRate = nil
            return
        }
        if pages.shared?.draft.householdId == id { return }
        pages.shared = nil
        pages.householdRate = nil
        pages.loadingTarget = true
        Task {
            defer { if pages.target == id { pages.loadingTarget = false } }
            if model.detail == nil { await model.refresh() }
            guard pages.target == id, let household = model.household, let me = model.people.meId else { return }
            var draft = SharedExpenseDraft(
                householdId: id, payerId: me, today: date,
                category: category.map(WireSharedCategory.init) ?? WireSharedCategory.other)
            draft.currency = household.currency
            var householdRate: RateChoice?
            if household.currency != item.currency {
                draft.setPaidCurrency(item.currency)
                if case .found(let choice, _) = await shell.rates.lookup(
                    item.currency, base: household.currency, date: date)
                {
                    draft.applyRate(choice)
                } else if household.currency == home, let rate {
                    draft.applyRate(rate)
                }
                if case .found(let choice, _) = await shell.rates.lookup(
                    household.currency, base: item.currency, date: date)
                {
                    householdRate = choice
                }
            }
            draft.amountText = SharedExpenseDraft.amountText(item.amount, currency: item.currency)
            draft.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.accountId = accountId
            draft.focus = nil
            guard pages.target == id else { return }
            pages.householdRate = householdRate
            withAnimation(.snappy(duration: 0.2)) {
                pages.shared = SharedExpenseFormModel(draft: draft, household: model)
            }
        }
    }

    private func addShared(_ split: SharedExpenseFormModel, household: WireHousehold) async {
        split.draft.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let category { split.draft.category = WireSharedCategory(category) }
        if split.draft.payerId != split.household.people.meId { split.draft.accountId = nil }
        split.draft.note = pages.note
        split.draft.receipt = pages.receipt
        split.draft.repeats = nil
        let typed = split.draft.exactTexts
        pages.prepareSharedForSave()
        guard case .expense(let expense)? = await split.save() else {
            pages.restorePaidShares(typed)
            return
        }
        if pages.receipt != nil { Task { await shell.receiptInbox.linksChanged() } }
        if let failure = await shell.purchaseInbox.resolve(
            item, WirePurchaseResolution(outcome: .added, entryId: expense.id, householdId: household.id))
        {
            problem = "The expense was added to \(household.name), but the purchase is still in your Inbox. \(failure)"
            return
        }
        var detail = "\(expense.title) · \(household.name)"
        if let frequency = pages.frequency, !split.draft.isForeign,
            case .failure(let failure)? = await split.scheduleFollowing(frequency)
        {
            detail += ". It doesn't repeat yet: \(failure.message)"
        }
        shell.notify("Expense added", detail: detail)
        close()
    }

    // MARK: Match

    @ViewBuilder private var matchContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Looks like the same purchase").cardSectionHeader().padding(.horizontal, 4)
            ForEach(Array(facts.matches.enumerated()), id: \.element.id) { index, match in
                MatchCard(
                    match: match, primary: index == 0, home: home, ledger: ledger, today: shell.today, now: shell.now()
                ) {
                    Task { await perform { await attach(match) } }
                }
                .disabled(working || !available)
                .accessibilityIdentifier("purchase.match.\(match.id)")
            }
            if let note = matchNote {
                Text(note).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
            }
        }
        PennyButton("Add as a new expense", systemImage: "plus", role: .secondary) { mode = .add }
            .accessibilityIdentifier("purchase.addNew")
        Button(role: .destructive) {
            Task { await perform(discardPurchase) }
        } label: {
            Label("Discard", systemImage: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(PennyColor.danger)
                .frame(maxWidth: .infinity, minHeight: Metrics.minTouchTarget)
        }
        .buttonStyle(.plain)
        .disabled(working || !available)
        .accessibilityIdentifier("purchase.discard")
    }

    private var matchNote: String? {
        let receipts = facts.matches.contains { if case .receipt = $0 { true } else { false } }
        let entries = facts.matches.contains { if case .entry = $0 { true } else { false } }
        let receipt = "Attaching to the receipt adds one expense with the receipt on it."
        let entry = "Attaching to the entry adds nothing new: the purchase leaves the Inbox."
        switch (receipts, entries) {
        case (true, true): return "\(receipt) \(entry)"
        case (true, false): return receipt
        case (false, true): return entry
        case (false, false): return nil
        }
    }

    private func attach(_ match: PurchaseInboxRules.Match) async {
        let failure: String?
        switch match {
        case .receipt(let receipt, _):
            failure = await shell.attachPurchase(facts, toReceipt: receipt, ledger: ledger)
        case .entry(let entry, _):
            failure = await shell.attachPurchase(item, to: entry)
        }
        if let failure { problem = failure } else { close() }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheet(_ overlay: Overlay) -> some View {
        switch overlay {
        case .category:
            EntryCategoryPickerSheet(kind: .expense, selection: $categoryId, ledger: ledger) {
                self.overlay = nil
            }
        case .account:
            NavigationStack {
                EntryAccountPicker(selection: $accountId, ledger: ledger)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done", systemImage: "checkmark") { self.overlay = nil }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        case .date:
            EntryDatePickerSheet(date: $dateText, today: shell.today)
        case .rate:
            rateSheet
        }
    }

    private var rateSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Rate", text: $rateText)
                        .decimalEntry()
                        .accessibilityIdentifier("purchase.rateField")
                } header: {
                    Text("\(home) for 1 \(item.currency)")
                } footer: {
                    Text("The rate Penny converts this purchase at. You can change it later in Activity.")
                }
            }
            .navigationTitle("Exchange rate")
            .toolbarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { overlay = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") {
                        if let normalized = try? Currencies.normalizeRate(
                            rateText.replacingOccurrences(of: ",", with: "."))
                        {
                            rates.set(RateChoice(rate: normalized, status: .edited), for: item)
                            overlay = nil
                        }
                    }
                    .accessibilityIdentifier("purchase.rateSave")
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func dayText(_ day: CalendarDate) -> String {
        DayText.date(day).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }
}

// MARK: Pieces

/// The cards' grouped rows on the sheet's background (a solid surface, rounded).
struct DetailCard<Content: View>: View {
    /// Where the dividers start: past a row's 30pt tile, or at the text for rows without one.
    var dividerInset: Double = 58
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    subview
                    if index < subviews.count - 1 { Divider().padding(.leading, dividerInset) }
                }
            }
        }
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }
}

/// A row with a value or control at its trailing end.
struct DetailRow<Value: View>: View {
    var symbol: String?
    let title: String
    @ViewBuilder let value: Value

    var body: some View {
        HStack(spacing: 12) {
            if let symbol { DetailTile(symbol: symbol) }
            Text(title).foregroundStyle(PennyColor.label)
            Spacer(minLength: 12)
            value
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}

/// A row that opens something: its value, an optional caption under it, and a chevron.
struct DetailButtonRow: View {
    var symbol: String?
    var tile: AnyView?
    let title: String
    let value: String?
    var caption: String?
    let action: () -> Void

    init(
        symbol: String? = nil, tile: AnyView? = nil, title: String, value: String?, caption: String? = nil,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.tile = tile
        self.title = title
        self.value = value
        self.caption = caption
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let tile {
                    tile
                } else if let symbol {
                    DetailTile(symbol: symbol)
                }
                Text(title).foregroundStyle(PennyColor.label)
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 1) {
                    if let value {
                        Text(verbatim: value)
                            .foregroundStyle(caption == nil ? PennyColor.secondaryLabel : PennyColor.label)
                            .lineLimit(1)
                    }
                    if let caption {
                        Text(verbatim: caption).font(.footnote).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    }
                }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                    .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

/// The cards' neutral 30pt tile for a detail row.
struct DetailTile: View {
    let symbol: String

    var body: some View {
        CategoryIcon.neutral(symbol: symbol, size: 30)
    }
}

/// An emailed receipt or an entry that may be the same purchase, with Attach to this.
private struct MatchCard: View {
    let match: PurchaseInboxRules.Match
    let primary: Bool
    let home: String
    let ledger: Ledger
    let today: CalendarDate
    let now: Date
    let attach: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch match {
            case .receipt(let receipt, let apart):
                HStack(spacing: 12) {
                    PurchaseReceiptThumbnail()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: "\(ReceiptInboxText.sender(receipt)) receipt").font(.headline).lineLimit(1)
                        Text(verbatim: PurchaseText.emailed(receipt.receivedAt, now: now)).font(.subheadline)
                            .foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                reason("Same merchant, \(PurchaseInboxRules.apartText(apart))")
            case .entry(let entry, let sameCard):
                let category = ledger.category(id: entry.categoryId)
                HStack(spacing: 12) {
                    CategoryIcon(
                        symbol: EntryText.tileSymbol(.expense, category: category),
                        color: EntryText.tileColor(.expense, category: category, id: entry.categoryId))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: entry.title).font(.headline).lineLimit(1)
                        Text(
                            verbatim: ShortcutText.meta(
                                entry, category: category, account: entry.accountId.flatMap { ledger.account(id: $0) },
                                today: today)
                        )
                        .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    MoneyText(entry.total, meaning: .expense, currency: home, style: .headline)
                }
                reason(PurchaseText.entryReason(entry, sameCard: sameCard, today: today))
            }
            PennyButton("Attach to this", systemImage: "link", role: primary ? .primary : .secondary, action: attach)
        }
        .padding(16)
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    private func reason(_ text: String) -> some View {
        Label {
            Text(text).foregroundStyle(PennyColor.secondaryLabel)
        } icon: {
            Image(systemName: "link").foregroundStyle(PennyColor.tint)
        }
        .font(.subheadline)
    }
}

/// A small paper with lines, for an emailed receipt.
private struct PurchaseReceiptThumbnail: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach([26.0, 20, 24], id: \.self) { width in
                Capsule().fill(PennyColor.tertiaryLabel.opacity(0.5)).frame(width: width, height: 3)
            }
        }
        .frame(width: 44, height: 54)
        .background(PennyColor.background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(PennyColor.separator))
        .accessibilityHidden(true)
    }
}

/// iPhone pushes the purchase's pages inside its sheet; iPad opens them as a wide form sheet over
/// the Inbox (`ipad-capture-split-shares`, `ipad-capture-details`).
private struct PurchasePagePresentation<Page: View>: ViewModifier {
    @Environment(ShellModel.self) private var shell
    @Binding var page: PurchasePage?
    let inPane: Bool
    @ViewBuilder let content: (PurchasePage) -> Page

    func body(content view: Content) -> some View {
        if inPane {
            view.sheet(item: $page) { page in
                NavigationStack { content(page) }
                    .environment(shell)
                    // The cards' two-column sheet, centered over the Inbox: wider than a form, not the page.
                    .frame(idealWidth: 800, idealHeight: 640)
                    .presentationSizing(.form.fitted(horizontal: true, vertical: true))
            }
            .sensoryFeedback(.impact(weight: .light), trigger: page) { _, new in new != nil }
        } else {
            view.navigationDestination(item: $page) { page in content(page) }
                .sensoryFeedback(.selection, trigger: page) { _, new in new != nil }
        }
    }
}

enum PurchaseSheetText {
    static func method(_ mode: SharedSplitMode) -> String {
        switch mode {
        case .equal: "Equally"
        case .exact: "By amount"
        case .percent: "By percent"
        }
    }
}
