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

    /// The ledger's currency code, for the Amount row's symbol.
    private var currency: String { model.home.rawValue }

    /// "0.00", or "0" for a yen ledger and "0.000" for a dinar one.
    private var placeholder: String { AmountInput.placeholder(minorUnits: model.home.minorUnits) }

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
                            Text(AmountDisplay.symbol(currency))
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
            if model.draft.kind == .expense, model.suggestion == nil { Text("Reports count only your share.") }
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
            model.isNew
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
