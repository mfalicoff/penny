import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The schedule form (`schedule-form` card, MAZ-257), as a sheet: what the schedule records (kind,
/// then name, amount and your share in one group), its category (the category picker), account,
/// next date and how often it repeats, then a note.
/// Editing changes future occurrences only; entries it already recorded keep their details. A
/// new schedule records its first date and repeats from there. A new account or category can
/// be created inline without losing this draft. A failed save keeps the draft and the reason.
struct ScheduleFormSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @State private var model: ScheduleFormModel
    @State private var addingAccount = false
    @State private var pickingCategory = false
    @State private var pickingCurrency = false
    /// Where a schedule in another currency gets its rate (contract 2.8.0); the rate is the draft's.
    @State private var rateSource = ScheduleRateSource.loading
    @State private var rateLookup = 0
    /// A rate typed when none is known (rates off and none used before for that currency).
    @State private var typedRate = ""

    init(rule: RecurringRule, home: Currency) {
        _model = State(initialValue: ScheduleFormModel(rule: rule, home: home))
    }

    init(today: CalendarDate, categories: [LedgerCategory], home: Currency) {
        _model = State(initialValue: ScheduleFormModel(today: today, categories: categories, home: home))
    }

    /// Make it a schedule (MAZ-290, `iphone-schedule-suggested`): the form filled in from a suggestion,
    /// with the matched entries under it, read-only.
    init(suggestion: RecurringSuggestion, home: Currency) {
        _model = State(initialValue: ScheduleFormModel(suggestion: suggestion, home: home))
    }

    var body: some View {
        let ledger = shell.workspace.load.ledger ?? Ledger(categories: [])
        NavigationStack {
            Form {
                if let failure = model.failure {
                    Section {
                        SaveErrorBanner(failure: failure, retry: { save(ledger) })
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                Section {
                    Picker(
                        "Kind",
                        selection: Binding(
                            get: { model.draft.kind }, set: { model.setKind($0, categories: ledger.categories) })
                    ) {
                        ForEach(EntryKind.allCases, id: \.self) { Text(OrganizeText.kind($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .accessibilityIdentifier("scheduleForm.kind")
                }
                if let suggestion = model.suggestion {
                    Section {
                        filledIn(suggestion)
                            .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
                amountSection
                detailsSection(ledger)
                if let suggestion = model.suggestion {
                    matchedSection(suggestion, ledger: ledger)
                } else {
                    CardSection("Note") {
                        TextField("Optional", text: $model.draft.note, axis: .vertical)
                            .lineLimit(1...4)
                            .accessibilityLabel("Note")
                            .accessibilityIdentifier("scheduleForm.note")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            // The segmented control sits right under the bar, as on the card.
            .contentMargins(.top, 0, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .scheduleSectionSpacing()
            .background(PennyColor.background)
            .disabled(model.isSaving)
            .navigationTitle(model.title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("scheduleForm.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { save(ledger) }
                        .disabled(model.isSaving)
                        .accessibilityIdentifier("scheduleForm.save")
                }
            }
            .sheet(isPresented: $addingAccount) {
                AccountFormSheet { model.accountCreated($0) }.environment(shell)
            }
            .sheet(isPresented: $pickingCurrency) {
                CurrencyPickerSheet(
                    selection: code, home: model.home.rawValue, recent: CurrencyUsage(ledger).uses.map(\.code)
                ) { picked in
                    model.draft.setCurrency(picked, home: model.home)
                    typedRate = ""
                }
            }
            .onAppear { lookUpRate(ledger) }
            .onChange(of: model.draft.currency) { lookUpRate(ledger) }
            .onChange(of: model.draft.date) { if model.isNew { lookUpRate(ledger) } }
            .sheet(isPresented: $pickingCategory) {
                EntryCategoryPickerSheet(
                    kind: model.draft.kind, selection: $model.draft.categoryId, ledger: ledger,
                    editCategories: { pickingCategory = false })
            }
            .pennySolidBars()
        }
        .tint(PennyColor.tint)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(model.isSaving)
        .accessibilityIdentifier("screen.scheduleForm")
    }

    /// The currency the schedule repeats in: the ledger's, or another (contract 2.8.0).
    private var code: String { model.draft.currency ?? model.home.rawValue }
    private var foreign: Bool { model.draft.foreignCurrency(home: model.home) != nil }

    /// "0.00", or "0" for yen and "0.000" for dinars.
    private var placeholder: String { AmountInput.placeholder(minorUnits: model.draft.minorUnits(home: model.home)) }

    /// The card's first group: Name and Amount as labelled rows with the value on the right, then
    /// Your share for an expense.
    private var amountSection: some View {
        Section {
            LabeledContent("Name") {
                TextField("Rent, Payday, Streaming", text: $model.draft.title)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Name")
                    .accessibilityIdentifier("scheduleForm.title")
            }
            LabeledContent("Amount") {
                // "$75.00" as on the card: the field fills the rest of the row, so the whole width
                // stays tappable, and the currency symbol is a fixed label drawn just before the
                // typed number (the hidden copy of it keeps the symbol against the digits).
                TextField(placeholder, text: $model.draft.amount)
                    .scheduleMoneyEntry()
                    .monospacedDigit()
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .trailing) {
                        HStack(spacing: 0) {
                            Text(
                                foreign
                                    ? CurrencyText.symbol(code, home: model.home.rawValue) : AmountDisplay.symbol(code))
                            Text(model.draft.amount.isEmpty ? placeholder : model.draft.amount).hidden()
                        }
                        .monospacedDigit()
                        .lineLimit(1)
                        // The label color, like the typed digits (a labelled row would grey it).
                        .foregroundStyle(PennyColor.label)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .accessibilityLabel("Amount")
                    .accessibilityIdentifier("scheduleForm.amount")
            }
            // The card's Currency row (`iphone-schedule-form-currency`): it opens the currency picker.
            Button {
                pickingCurrency = true
            } label: {
                HStack(spacing: 6) {
                    Text("Currency").foregroundStyle(PennyColor.label)
                    Spacer()
                    Text(code).foregroundStyle(PennyColor.secondaryLabel)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(PennyColor.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Currency, \(Currencies.info(code)?.name ?? code)")
            .accessibilityIdentifier("scheduleForm.currency")
            if model.draft.kind == .expense {
                Picker("Your share", selection: $model.draft.split) {
                    Text("All of it").tag(Money.SplitMode.full)
                    Text("Split equally").tag(Money.SplitMode.equal)
                    Text("An amount").tag(Money.SplitMode.amount)
                    Text("A percentage").tag(Money.SplitMode.percent)
                }
                .tint(PennyColor.secondaryLabel)
                .accessibilityIdentifier("scheduleForm.split")
                if model.draft.split != .full {
                    TextField(Self.sharePrompt(model.draft.split), text: $model.draft.shareInput)
                        .scheduleMoneyEntry()
                        .accessibilityLabel(Self.sharePrompt(model.draft.split))
                        .accessibilityIdentifier("scheduleForm.share")
                }
            }
        } footer: {
            // The filled-in form (`iphone-schedule-suggested`) goes straight on to Schedule.
            let share = model.draft.kind == .expense && model.suggestion == nil ? "Reports count only your share." : ""
            if foreign {
                Text([convertedLine, share].filter { !$0.isEmpty }.joined(separator: " "))
                    .monospacedDigit()
                    .accessibilityIdentifier("scheduleForm.converted")
            } else if !share.isEmpty {
                Text(share)
            }
        }
    }

    private func detailsSection(_ ledger: Ledger) -> some View {
        let categories = ledger.categories.filter { $0.kind == model.draft.kind }
        let category = categories.first { $0.id == model.draft.categoryId }
        return Section {
            // The card's Category row: the category's tile and name, opening the category picker
            // (Most used, every category and New, so the draft stays).
            Button {
                pickingCategory = true
            } label: {
                HStack(spacing: 8) {
                    Text("Category").foregroundStyle(PennyColor.label)
                    Spacer()
                    if let category {
                        Image(systemName: EntryText.tileSymbol(model.draft.kind, category: category))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(
                                EntryText.tileColor(model.draft.kind, category: category, id: category.id),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .accessibilityHidden(true)
                    }
                    Text(category?.name ?? "Choose").foregroundStyle(PennyColor.secondaryLabel)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(PennyColor.tertiaryLabel)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Category, \(category?.name ?? "none")")
            .accessibilityIdentifier("scheduleForm.category")
            // The card's Account menu; New account… is its last item, so the draft stays.
            Picker("Account", selection: accountChoice) {
                Text("None").tag(AccountChoice.account(nil))
                if let id = model.draft.accountId, ledger.account(id: id) == nil {
                    Text("Removed account").tag(AccountChoice.account(id))
                }
                ForEach(ledger.accounts, id: \.id) { Text($0.name).tag(AccountChoice.account($0.id)) }
                Divider()
                Label("New account…", systemImage: "plus").tag(AccountChoice.new)
            }
            .tint(PennyColor.secondaryLabel)
            .accessibilityIdentifier("scheduleForm.account")
            DatePicker(
                model.isNew ? "First date" : "Next date",
                selection: Binding(
                    get: { DayText.date(model.date ?? shell.today) },
                    set: { model.date = CalendarDate($0) }),
                in: DayText.date(.earliest)...DayText.date(.latest), displayedComponents: .date
            )
            .accessibilityIdentifier("scheduleForm.date")
            Picker(
                "Repeats",
                selection: Binding(
                    get: { model.draft.frequency ?? .monthly }, set: { model.draft.frequency = $0 })
            ) {
                ForEach(RecurrenceFrequency.allCases, id: \.self) { Text(ScheduleText.frequency($0)).tag($0) }
            }
            .tint(PennyColor.secondaryLabel)
            .accessibilityIdentifier("scheduleForm.frequency")
            if foreign { rateRow }
        } header: {
            Text("Schedule").cardSectionHeader()
        } footer: {
            if let suggestion = model.suggestion {
                Text(
                    "The first date is the next one after your latest \(suggestion.title) entry, so nothing is "
                        + "recorded twice.")
            } else {
                scheduleFooter
            }
        }
    }

    private var scheduleFooter: some View {
        Text(
            foreign
                ? (model.isNew ? "Penny records the first date now, then on each date as it comes. " : "")
                    + ScheduleRateText.rule(rateSource, code: code, home: model.home.rawValue)
                : model.isNew
                    ? "Penny records the first date now, then on each date as it comes. On the 29th to 31st, "
                        + "shorter months use their last day."
                    : "Changes apply to future occurrences. Recorded entries keep their original details.")
    }

    /// The card's `.from` note under the kind: where the form's values came from.
    private func filledIn(_ suggestion: RecurringSuggestion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "repeat").font(.body.weight(.semibold)).foregroundStyle(PennyColor.tintText)
                .accessibilityHidden(true)
            Text("Filled in from \(suggestion.count) \(suggestion.title) entries.").font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Already in your activity: the matched entries, newest first, read-only. They stay as they
    /// are: the schedule starts after the latest one and never links them.
    private func matchedSection(_ suggestion: RecurringSuggestion, ledger: Ledger) -> some View {
        Section {
            ForEach(suggestion.entryIds.compactMap(ledger.entry(id:)), id: \.id) { entry in
                MatchedEntryRow(entry: entry, currency: ledger.currency.rawValue, today: shell.today)
            }
        } header: {
            HStack {
                Text("Already in your activity").cardSectionHeader()
                Spacer()
                Text("\(suggestion.count)").font(.footnote.weight(.medium)).foregroundStyle(PennyColor.secondaryLabel)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("scheduleForm.matched")
        } footer: {
            Text("These entries stay as they are.")
        }
    }

    /// "≈ $15.10 CAD at today's rate.", or the last rate's, or what's missing.
    private var convertedLine: String {
        guard let total = model.draft.convertedTotal(home: model.home) else {
            return rateSource == .loading ? "Looking up the rate…" : "Enter a rate to convert."
        }
        let amount = "≈ \(MoneyFormat.amount(total, currency: model.home.rawValue)) \(model.home.rawValue)"
        switch rateSource {
        case .last: return "\(amount) at your last rate."
        case .typed: return "\(amount)."
        case .latest, .loading: return "\(amount) at today's rate."
        }
    }

    /// The card's Rate row: "On each entry's date", since each entry converts at the rate for its own
    /// date. With no rate to look up, "Your last rate" (what its entries use, provisionally; owner
    /// decision 2026-11-28), or a field for one when none was ever used.
    @ViewBuilder private var rateRow: some View {
        switch rateSource {
        case .typed:
            LabeledContent("Rate") {
                HStack(spacing: 4) {
                    Text("1 \(code) =").foregroundStyle(PennyColor.secondaryLabel)
                    TextField("Rate", text: $typedRate)
                        .scheduleMoneyEntry()
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                        .accessibilityLabel("Exchange rate: \(model.home.rawValue) for 1 \(code)")
                        .accessibilityIdentifier("scheduleForm.rateField")
                    Text(model.home.rawValue).foregroundStyle(PennyColor.secondaryLabel)
                }
            }
            .onChange(of: typedRate) { applyTyped() }
        case .last:
            LabeledContent("Rate") {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("Your last rate").foregroundStyle(PennyColor.secondaryLabel)
                    if let rate = model.draft.rate {
                        Text("\(CurrencyText.rateLine(code, rate: rate, home: model.home.rawValue)) · provisional")
                            .font(.caption).foregroundStyle(PennyColor.secondaryLabel).monospacedDigit()
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("scheduleForm.rate")
        case .latest, .loading:
            LabeledContent("Rate") {
                Text("On each entry's date").foregroundStyle(PennyColor.secondaryLabel)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("scheduleForm.rate")
        }
    }

    /// The rate a schedule in another currency is saved with: the latest (for a new schedule, the
    /// one for its first date, which its first entry records), else the last used for that
    /// currency, else one to type. The rule only keeps it as a stand-in: each entry it records
    /// gets the rate for its own date.
    private func lookUpRate(_ ledger: Ledger) {
        guard let foreignCode = model.draft.foreignCurrency(home: model.home) else { return }
        let today = shell.today
        let date = model.isNew ? (model.date ?? today) : today
        let home = model.home
        rateLookup += 1
        let lookup = rateLookup
        if case .typed = rateSource {} else { rateSource = .loading }
        Task {
            let result = await shell.rates.lookup(foreignCode, home: home, date: date)
            guard lookup == rateLookup, model.draft.currency == foreignCode else { return }
            let off: Bool
            switch result {
            case .found(let choice, _):
                model.draft.rateStatus = nil
                model.draft.applyRate(choice)
                rateSource = .latest
                return
            case .off: off = true
            case .unavailable: off = false
            }
            if let last = Currencies.lastRateUsed(ledger.transactions, currency: foreignCode) {
                model.draft.rateStatus = nil
                model.draft.applyRate(RateChoice(rate: last.rate, status: .provisional, date: last.rateDate))
                rateSource = .last(off: off)
            } else {
                rateSource = .typed(off: off)
                applyTyped()
            }
        }
    }

    private func applyTyped() {
        if let rate = try? Currencies.normalizeRate(typedRate) {
            model.draft.applyRate(RateChoice(rate: rate, status: .edited))
        } else {
            model.draft.rate = nil
            model.draft.rateStatus = nil
            model.draft.rateDate = nil
        }
    }

    private enum AccountChoice: Hashable {
        case account(String?)
        case new
    }

    private var accountChoice: Binding<AccountChoice> {
        Binding(
            get: { .account(model.draft.accountId) },
            set: { choice in
                switch choice {
                case .account(let id): model.draft.accountId = id
                case .new: addingAccount = true
                }
            })
    }

    static func sharePrompt(_ mode: Money.SplitMode) -> String {
        switch mode {
        case .equal: "Number of people"
        case .percent: "Your percentage"
        case .amount, .full: "Your share"
        }
    }

    private func save(_ ledger: Ledger) {
        Task {
            let saved = await model.save(
                categories: ledger.categories, with: { await shell.commit($0, summary: $1) })
            if saved != nil { dismiss() }
        }
    }
}

extension View {
    /// The card's compact gaps between groups (iOS only; the host tests build for macOS).
    fileprivate func scheduleSectionSpacing() -> some View {
        #if os(iOS)
            listSectionSpacing(.compact)
        #else
            self
        #endif
    }

    /// A money field: the decimal keypad on iOS.
    func scheduleMoneyEntry() -> some View {
        #if os(iOS)
            keyboardType(.decimalPad)
        #else
            self
        #endif
    }
}

/// Where a schedule in another currency gets its rate (contract 2.8.0).
enum ScheduleRateSource: Equatable {
    case loading
    /// The latest rate the server has.
    case latest
    /// Rates aren't fetched (`off`) or the currency isn't quoted: the last rate used for it.
    case last(off: Bool)
    /// Nothing to look up and no rate used before: one the person types.
    case typed(off: Bool)
}

enum ScheduleRateText {
    /// How each entry of a schedule in another currency gets its rate (the card's footer).
    static func rule(_ source: ScheduleRateSource, code: String, home: String) -> String {
        switch source {
        case .last(let off), .typed(let off):
            let lead =
                off
                ? "Your server doesn't fetch exchange rates, so each"
                : "There's no European Central Bank rate for \(code) right now, so each"
            return "\(lead) entry uses the last rate you used for \(code), marked provisional. "
                + "You can change it on the entry."
        case .latest, .loading:
            return "Each entry converts to \(home) at the European Central Bank rate for its own date, so "
                + "its \(home) amount can change from month to month."
        }
    }
}
