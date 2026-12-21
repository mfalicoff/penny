import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Add and edit entry (`add-expense`, `add-income`, `add-investment`, `edit-entry` cards;
/// `/entries/new` and the widget +). A sheet with the type, a large amount with an
/// always-visible keypad on iPhone (the keyboard on iPad), a name, the most used categories as
/// chips, and labeled Date, Account and Split rows; receipt, repeat, trip and note sit behind
/// one disclosure row. Save is the toolbar check, so the keyboard never covers it.
///
/// The draft lives in an `EntryFormModel` for the whole sheet: nested pickers, inline account
/// and category creation and failed saves never lose it. Closing with changes asks first; a
/// sheet replaced by something else (a deep link, Settings) keeps the draft on the shell's
/// shelf and restores it next time.
///
/// Split: the Split row opens the one Split view (`SplitPage`), as the Inbox's purchase sheet
/// does. A new expense can go to a household or shared trip there instead (Add to). The same sheet
/// then shows the shared expense form, laid out the same way, with what was typed and the split
/// chosen carried over (`EntryHandoff`); choosing Just me brings it back.
struct EntryFormSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let mode: EntryEditor.Mode

    /// The household a new expense goes to, with what was typed: shows the shared form.
    @State private var shared: SharedEntry?
    /// Back from the shared form: what was typed there, for a fresh personal form.
    @State private var personal: EntryHandoff?
    /// Bumped on every switch, so each form starts from its handoff.
    @State private var generation = 0
    @State private var started = false

    struct SharedEntry {
        let model: HouseholdModel
        let handoff: EntryHandoff?
    }

    var body: some View {
        Group {
            if let shared {
                SharedExpenseFormSheet(request: .new, model: shared.model, handoff: shared.handoff, scope: scope)
                    .environment(shell)
                    .id(generation)
                    .task { await shared.model.refresh() }
            } else {
                NavigationStack {
                    WorkspaceContent { ledger in
                        EntryForm(mode: mode, ledger: ledger, handoff: personal, scope: mode == .new ? scope : nil)
                    }
                    .toolbar {
                        if shell.workspace.load.ledger == nil {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark") { dismiss() }
                                    .neutralToolbarGlyph()
                            }
                        }
                    }
                    .pennySolidBars()
                }
                .id(generation)
                // iPad: a centered sheet wide enough for the two-column form (`ipad-add-entry`).
                .presentationSizing(EntrySheetSizing())
                .accessibilityIdentifier(mode == .new ? "screen.addEntry" : "screen.editEntry")
            }
        }
        .presentationDetents([.large])
        .onAppear(perform: start)
        .task {
            // The list the Household row offers; the Shared tab may not have read it yet.
            if mode == .new, shell.households.isAvailable, shell.households.load == .idle {
                await shell.households.refresh()
            }
        }
    }

    /// Where a new expense can go, or nil when there is nowhere but the personal ledger (the
    /// demo, or no households yet).
    private var scope: EntryScope? {
        guard mode == .new, shell.households.isAvailable else { return nil }
        var households = shell.households.households
        if let current = shared?.model.household, !households.contains(where: { $0.id == current.id }) {
            households.insert(current, at: 0)
        }
        guard !households.isEmpty || shared != nil else { return nil }
        return EntryScope(households: households, current: shared?.model.id, choose: choose)
    }

    /// A household's Expense button opened Add entry on that household (taken once).
    private func start() {
        guard !started else { return }
        started = true
        guard mode == .new, let id = shell.addEntryHouseholdId else { return }
        shell.addEntryHouseholdId = nil
        if let model = shell.households.model(for: id) { shared = SharedEntry(model: model, handoff: nil) }
    }

    private func choose(_ householdId: String?, _ handoff: EntryHandoff) {
        if let householdId, let model = shell.households.model(for: householdId) {
            shared = SharedEntry(model: model, handoff: handoff)
            personal = nil
        } else {
            shared = nil
            personal = handoff
        }
        generation += 1
    }
}

/// Pages pushed inside the entry sheet.
enum EntryFormPage: Hashable {
    case account
    case details
}

/// Sheets stacked over the entry form.
enum EntryFormOverlay: String, Identifiable {
    case date, split, category
    /// MAZ-151: the currency picker and the Exchange rate sheet.
    case currency, rate
    var id: String { rawValue }
}

private struct EntryForm: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass
    let mode: EntryEditor.Mode
    let ledger: Ledger
    /// What was typed in the shared form before Personal was chosen.
    var handoff: EntryHandoff?
    /// Where a new expense can go besides the personal ledger (new entries only).
    var scope: EntryScope?

    @State private var model: EntryFormModel?
    /// The Split view's state while its sheet is open, and the household split it ended on.
    @State private var split: SplitModel?
    @State private var pendingShared: SharedExpenseDraft?
    /// The household picked in the Split view (or a shared trip under Trip), applied once the
    /// sheet has gone.
    @State private var pendingHousehold: String??
    /// The receipt upload (MAZ-78). Owned by the form so it survives leaving More details; it
    /// is cancelled when the form closes.
    @State private var upload: ReceiptUploadModel?
    /// Save was pressed while a receipt was still uploading: nothing was saved.
    @State private var waitingForReceipt = false
    @State private var restored = false
    /// Set when the form closes on purpose (saved or discarded), so nothing is kept.
    @State private var closing = false
    @State private var confirmClose = false
    @State private var overlay: EntryFormOverlay?
    @State private var entryGone = false
    @FocusState private var titleFocused: Bool
    /// The income and investment Note row (iPhone): the keypad steps aside while it's typed.
    @FocusState private var noteFocused: Bool
    /// iPhone income: the amount field is being typed in.
    @FocusState private var amountFocused: Bool
    @State private var editingAmount = false
    @State private var width: Double = 0
    /// MAZ-151: the rate lookup for an entry in another currency, the latest one asked, the Rate
    /// row's refused-save shake and the selection haptic of a currency or rate choice.
    @State private var rateState = EntryRateState()
    @State private var rateLookup = 0
    @State private var rateShake = 0
    @State private var picked = 0

    var body: some View {
        Group {
            if let model {
                form(model)
            } else {
                Color.clear
            }
        }
        .onAppear { if model == nil { start() } }
    }

    private func start() {
        var editor: EntryEditor
        if mode == .new, let prefill = shell.addEntryInbox {
            // Receipt inbox › New expense (MAZ-184): an expense dated the day the email arrived,
            // titled with the sender, the amount empty and the receipt attached. A kept draft
            // stays on the shelf for next time.
            shell.addEntryInbox = nil
            editor = Self.fresh(mode, today: shell.today, ledger: ledger)
            if editor.draft.kind != .expense { editor.setKind(.expense, ledger: ledger) }
            editor.draft.title = prefill.title
            editor.draft.date = prefill.date.description
            editor.draft.receipt = prefill.receipt
        } else if mode == .new, let handoff {
            // Back from the shared form: what was typed there, not an older kept draft.
            shell.drafts.discard(mode)
            editor = Self.fresh(mode, today: shell.today, ledger: ledger)
            handoff.apply(to: &editor, ledger: ledger)
        } else if let kept = shell.drafts.take(mode) {
            editor = kept
            restored = true
        } else {
            editor = Self.fresh(mode, today: shell.today, ledger: ledger)
        }
        // Trip expense (MAZ-76): a fresh new expense opens on that trip. A kept draft comes back
        // as it was typed; the request is used up either way.
        if mode == .new, let tripId = shell.addEntryTripId {
            shell.addEntryTripId = nil
            if !restored { editor.start(onTrip: tripId, ledger: ledger) }
        }
        // The empty Home's kind tiles: a fresh entry opens on that kind; a kept draft comes back
        // as it was typed, and the request is used up either way.
        if mode == .new, let kind = shell.addEntryKind {
            shell.addEntryKind = nil
            if !restored, editor.draft.kind != kind { editor.setKind(kind, ledger: ledger) }
        }
        // The Add expense control (MAZ-291): a fresh expense on the default account. A kept draft
        // comes back as it was typed; the request is used up either way.
        if mode == .new, shell.addEntryQuick {
            shell.addEntryQuick = false
            if !restored { editor.startQuickAdd(ledger: ledger) }
        }
        let shell = self.shell
        let mode = self.mode
        model = EntryFormModel(editor: editor) { change, summary in
            let failure = await shell.commit(change, summary: summary)
            // The shelf holds the draft while the save runs (the sheet may be replaced by a
            // deep link meanwhile); it goes only once the save succeeded, so a failure that
            // lands after the sheet closed leaves the draft to come back to.
            if failure == nil { shell.drafts.discard(mode) }
            return failure
        }
        let formModel = model
        upload = ReceiptUploadModel(transfers: shell.receipts) { receipt in
            formModel?.editor.draft.receipt = receipt
        }
    }

    static func fresh(_ mode: EntryEditor.Mode, today: CalendarDate, ledger: Ledger) -> EntryEditor {
        switch mode {
        case .new: EntryEditor(new: .expense, today: today, ledger: ledger)
        case .edit(let entry): EntryEditor(editing: entry, home: ledger.currency)
        }
    }

    /// The iPhone keypad, except for income (`iphone-add-income` shows none: the rows and the
    /// expected-pay callout stay in view, and the amount is typed with the number pad).
    private var showsKeypad: Bool {
        sizeClass != .regular && model?.draft.kind != .income && !titleFocused && !noteFocused
    }

    /// Income's amount on iPhone is a field, as on iPad, shown formatted until it is tapped.
    private var typesAmount: Bool { sizeClass == .regular || model?.draft.kind == .income }

    /// iPad (`ipad-add-entry`, MAZ-182): the amount, name and categories on the left, the
    /// details on the right, and the type in the toolbar, when the sheet is wide enough.
    private var isTwoColumn: Bool { sizeClass == .regular && Self.isTwoColumn(width: width) }

    /// The two columns need a sheet this wide.
    static func isTwoColumn(width: Double) -> Bool { width >= 600 }

    private func kindPicker(_ model: EntryFormModel) -> some View {
        Picker(
            "Type", selection: Binding(get: { model.draft.kind }, set: { model.editor.setKind($0, ledger: ledger) })
        ) {
            ForEach(EntryKind.allCases, id: \.self) { Text(EntryText.kind($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("entryForm.kind")
    }

    private func titleField(_ model: EntryFormModel) -> some View {
        @Bindable var model = model
        return TextField("What was it for?", text: $model.editor.draft.title)
            .nameEntry()
            .focused($titleFocused)
            .submitLabel(.done)
            .font(.body)
            .padding(.horizontal, 14)
            .frame(minHeight: ControlSize.compactRow)
            .background(
                PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            )
            .accessibilityLabel("Name")
            .accessibilityIdentifier("entryForm.title")
    }

    private func categoryChips(_ model: EntryFormModel) -> some View {
        @Bindable var model = model
        return EntryCategoryChips(
            kind: model.draft.kind, selection: $model.editor.draft.categoryId, ledger: ledger, wraps: isTwoColumn,
            more: { overlay = .category })
    }

    @ViewBuilder
    private func futureDateNote(_ draft: EntryDraft) -> some View {
        if let date = CalendarDate.ledgerDate(draft.date), date > shell.today {
            let note = EntryText.futureDate(draft.kind, date: date, today: shell.today)
            StatusBanner(tone: .info, title: note.title, message: note.message, symbol: "clock")
                .accessibilityIdentifier("entryForm.futureDate")
        }
    }

    /// A small upper-case label over a group of the two-column form ("CATEGORY", "DETAILS").
    private func groupLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.footnote.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.leading, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func form(_ model: EntryFormModel) -> some View {
        @Bindable var model = model
        let draft = model.draft
        ScrollView {
            VStack(spacing: 12) {
                banners(model)
                if isTwoColumn {
                    HStack(alignment: .top, spacing: 28) {
                        VStack(spacing: 20) {
                            amount(model).padding(.top, 24)
                            titleField(model)
                            VStack(spacing: 8) {
                                groupLabel("Category")
                                categoryChips(model)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        VStack(spacing: 8) {
                            groupLabel("Details")
                            rows(model)
                            EntryRateNote(draft: draft, state: rateState, today: shell.today)
                            groupLabel("Note").padding(.top, 12)
                            noteField(model)
                            futureDateNote(draft)
                        }
                        .frame(maxWidth: .infinity)
                    }
                } else {
                    amount(model)
                    titleField(model)
                    categoryChips(model)
                    rows(model)
                    EntryRateNote(draft: draft, state: rateState, today: shell.today)
                    if !model.editor.isNew {
                        // `iphone-edit-entry`: an edit never changes the schedule it came from.
                        Text("Editing changes this entry only. Change future dates in Recurring.")
                            .font(.footnote)
                            .foregroundStyle(PennyColor.secondaryLabel)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                    }
                    futureDateNote(draft)
                }
            }
            .padding(.horizontal, isTwoColumn ? 28 : Metrics.gutter)
            .padding(.vertical, 12)
        }
        .onGeometryChange(for: Double.self) {
            $0.size.width
        } action: {
            width = $0
        }
        .scrollDismissesKeyboard(.interactively)
        .background(PennyColor.background)
        .safeAreaInset(edge: .bottom) {
            if showsKeypad {
                AmountKeypad { key in
                    model.editor.draft.amount = AmountInput.apply(
                        key, to: model.draft.amount, minorUnits: model.draft.minorUnits(home: model.editor.home))
                }
            } else if isTwoColumn {
                EntryShortcutFooter()
            }
        }
        .navigationTitle(model.editor.isNew ? "Add entry" : "Edit entry")
        .toolbarTitleDisplayModeInline()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close", systemImage: "xmark") { close(model) }
                    .neutralToolbarGlyph()
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("entryForm.close")
            }
            // The type sits in the bar between × and ✓, with no title, as on the cards. An edit keeps
            // its type and says "Edit entry" there instead (`iphone-edit-entry`).
            ToolbarItem(placement: .principal) {
                if model.editor.isNew {
                    kindPicker(model).frame(width: isTwoColumn ? 320 : 236)
                } else {
                    Text("Edit entry").font(.headline).accessibilityAddTraits(.isHeader)
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                // iPad: a labelled "Add expense" capsule; ⌘↩ saves (`ipad-add-entry`).
                EntrySaveButton(
                    saving: model.editor.isSaving,
                    title: isTwoColumn ? EntryText.saveTitle(model.draft.kind, isNew: model.editor.isNew) : nil,
                    // MAZ-151: no rate yet, so it can't save (`iphone-entry-rate-manual`); a tap still
                    // says why, with the Rate row's shake.
                    waiting: model.draft.foreignCurrency(home: ledger.currency) != nil && model.draft.rate == nil
                ) { save(model) }
            }
        }
        .navigationDestination(for: EntryFormPage.self) { page in
            switch page {
            case .account:
                EntryAccountPicker(selection: $model.editor.draft.accountId, ledger: ledger)
            case .details:
                if let upload {
                    EntryExtrasView(
                        model: model, upload: upload, ledger: ledger,
                        sharedTrips: sharedTrips(model),
                        chooseSharedTrip: { id in
                            pendingHousehold = .some(id)
                            applyHousehold(model)
                        },
                        chooseHousehold: offersHousehold(model) ? { openSplit(model) } : nil,
                        save: { save(model) })
                }
            }
        }
        .sheet(item: $overlay, onDismiss: { applyHousehold(model) }) { overlay in
            switch overlay {
            case .date:
                EntryDatePickerSheet(date: $model.editor.draft.date, today: shell.today)
            case .split:
                if let split {
                    let targets = splitTargets(model)
                    NavigationStack {
                        SplitPage(
                            split: split, households: targets, showsAddTo: !targets.isEmpty,
                            subtitle: SplitText.subtitle(
                                title: draft.title, total: split.amount, currency: split.currency),
                            twoColumn: false, cancel: { self.overlay = nil },
                            choose: { id in split.choose(id, seed: splitSeed(model), shell: shell) },
                            done: { applySplit(split, model: model) })
                    }
                    .environment(shell)
                    .presentationDetents([.large])
                }
            case .category:
                EntryCategoryPickerSheet(
                    kind: draft.kind, selection: $model.editor.draft.categoryId, ledger: ledger)
            case .currency:
                CurrencyPickerSheet(
                    selection: draft.currency ?? ledger.currency.rawValue, home: ledger.currency.rawValue,
                    trip: draft.tripId.flatMap(ledger.trip(id:))?.currency,
                    recent: CurrencyUsage(ledger).uses.map(\.code)
                ) { code in
                    picked += 1
                    chooseCurrency(code, model: model)
                }
                .tripNote(draft.tripId.flatMap(ledger.trip(id:)).map { "\($0.name)'s currency" })
            case .rate:
                ExchangeRateSheet(
                    subject: ExchangeRateSubject(entry: draft, home: ledger.currency),
                    published: rateState.published, source: rateState.source,
                    lastUsed: draft.currency.flatMap(CurrencyUsage(ledger).lastRate)
                ) { choice in
                    withAnimation(.snappy) {
                        // Use the published rate replaces an edited one; a typed rate is edited.
                        if choice.status != .edited { model.editor.draft.rateStatus = nil }
                        model.editor.draft.applyRate(choice)
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.editor.isDirty && !model.editor.isSaved)
        .confirmationDialog("Close this entry?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { finish(discard: true) }
                .accessibilityIdentifier("entryForm.discard")
            Button("Keep as draft") { finish(discard: false) }
                .accessibilityIdentifier("entryForm.keepDraft")
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("Keep it as a draft to finish later, or discard what you entered.")
        }
        .pennyHaptic(.refused, trigger: model.refusedCount)
        // MAZ-151: picking a currency (the rate sheet plays its own).
        .pennyHaptic(.select, trigger: picked)
        // A new date or currency looks the rate up again, unless the person edited it.
        .onChange(of: draft.date) { lookUpRate(model, apply: true) }
        .onChange(of: draft.currency) { lookUpRate(model, apply: true) }
        // MAZ-151 phase 2: choosing a trip with its own currency starts a new entry in it.
        .onChange(of: draft.tripId) {
            guard model.editor.isNew, model.draft.currency == nil,
                let code = model.draft.tripId.flatMap(ledger.trip(id:))?.currency
            else { return }
            chooseCurrency(code, model: model)
        }
        .onAppear { lookUpRate(model, apply: model.draft.rate == nil) }
        .animation(.snappy, value: draft.rateStatus)
        .animation(.snappy, value: draft.currency)
        // Opening or closing one of the form's own pickers (the category menu, date, split): a light impact.
        .pennyHaptic(.openClose, trigger: overlay)
        // The shelf always holds the latest unsaved draft while the sheet is open, so a sheet
        // replaced by a deep link or Settings (even from a pushed page) leaves it behind. Save
        // and Discard remove it.
        .onChange(of: model.editor) {
            if !closing { shell.drafts.keep(model.editor) }
        }
    }

    // MARK: Parts

    @ViewBuilder
    private func banners(_ model: EntryFormModel) -> some View {
        if restored {
            StatusBanner(tone: .info, title: "Your unsaved entry is back") {
                InlineActionButton("Discard") {
                    model.editor = Self.fresh(mode, today: shell.today, ledger: ledger)
                    restored = false
                }
                .accessibilityIdentifier("entryForm.discardDraft")
            }
            .accessibilityIdentifier("entryForm.restoredDraft")
        }
        if waitingForReceipt, upload?.isBusy == true {
            StatusBanner(
                tone: .info, title: "The receipt is still uploading",
                message: "Save once it's attached, or cancel the upload in Receipt, repeat, trip."
            )
            .accessibilityIdentifier("entryForm.receiptUploading")
        }
        if entryGone {
            StatusBanner(
                tone: .error, title: "This entry was deleted",
                message: "It was deleted on another device, so there is nothing left to edit."
            ) {
                InlineActionButton("Close") { finish(discard: true) }
            }
            .accessibilityIdentifier("entryForm.deleted")
        } else if let failure = model.editor.failure {
            if model.editor.hasConflict {
                StatusBanner(tone: .error, title: "Changed on another device", message: failure.message) {
                    InlineActionButton("Review latest") {
                        if !model.reviewLatest(in: ledger) { entryGone = true }
                    }
                    .accessibilityIdentifier("entryForm.reviewLatest")
                }
                .accessibilityIdentifier("entryForm.conflict")
            } else {
                StatusBanner(tone: .error, title: "Couldn't save", message: failure.message) {
                    if failure.rule == nil {
                        InlineActionButton("Try again") { save(model) }
                            .accessibilityIdentifier("entryForm.retry")
                    }
                }
                .accessibilityIdentifier("banner.saveError")
            }
        }
    }

    @ViewBuilder
    private func amount(_ model: EntryFormModel) -> some View {
        @Bindable var model = model
        let draft = model.draft
        let currency = draft.currency ?? ledger.currency.rawValue
        let symbol = CurrencyText.symbol(currency, home: ledger.currency.rawValue)
        VStack(spacing: 6) {
            if typesAmount, sizeClass != .regular, !editingAmount {
                // iPhone income: the formatted amount until it is tapped (`iphone-add-income`).
                Button {
                    editingAmount = true
                } label: {
                    AmountDisplay(text: draft.amount, kind: draft.kind, symbol: symbol, caret: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount")
                .accessibilityValue(draft.amount.isEmpty ? "Empty" : draft.amount)
                .accessibilityHint("Double-tap to type the amount.")
                .accessibilityIdentifier("entryForm.amount")
            } else if typesAmount {
                // The currency symbol before the typed amount, as on the keypad's display and the
                // `ipad-add-entry` card.
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text((draft.kind == .income ? "+" : "") + symbol)
                        .foregroundStyle(AmountDisplay.signStyle(draft.kind))
                        .accessibilityHidden(true)
                    TextField(
                        AmountInput.placeholder(minorUnits: draft.minorUnits(home: ledger.currency)),
                        text: $model.editor.draft.amount
                    )
                    .decimalEntry()
                    .focused($amountFocused)
                    .onAppear { if editingAmount { amountFocused = true } }
                    .onChange(of: amountFocused) { if !amountFocused { editingAmount = false } }
                    .fixedSize()
                    .foregroundStyle(EntryText.meaning(draft.kind).color)
                    // The copper caret after the amount, as on the card.
                    .tint(PennyColor.tint)
                    .accessibilityLabel("Amount")
                    .accessibilityIdentifier("entryForm.amount")
                }
                .modifier(HeroAmountFont())
                .frame(maxWidth: .infinity)
            } else {
                Button {
                    titleFocused = false
                    noteFocused = false
                } label: {
                    AmountDisplay(text: draft.amount, kind: draft.kind, symbol: symbol, caret: showsKeypad)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Amount")
                .accessibilityValue(draft.amount.isEmpty ? "Empty" : draft.amount)
                .accessibilityHint("Use the keypad below to type the amount.")
                .accessibilityIdentifier("entryForm.amount")
            }
            EntryCurrencyLine(draft: draft, home: ledger.currency, loading: rateState.loading) {
                titleFocused = false
                noteFocused = false
                overlay = .currency
            }
        }
        .frame(maxWidth: .infinity)
        // A save the rules refuse shakes the amount, with the error haptic (MAZ-287).
        .pennyShake(trigger: model.refusedCount)
    }

    /// The labelled rows, as on the cards: Date, Account and Split, then "Receipt, repeat, trip"
    /// for an expense on iPhone (`iphone-add-expense`), Repeat and Note rows for income and
    /// investments (`iphone-add-income`), and every detail as its own row on iPad
    /// (`ipad-add-entry`), where the note is a field under them.
    @ViewBuilder
    private func rows(_ model: EntryFormModel) -> some View {
        let draft = model.draft
        let currency = ledger.currency.rawValue
        let expense = draft.kind == .expense
        // The cards' rows are 46pt on the iPhone expense form and 48pt elsewhere.
        let height = isTwoColumn || !expense ? 48 : ControlSize.compactRow
        VStack(spacing: 0) {
            Button {
                overlay = .date
            } label: {
                EntryFieldRow(
                    "Date", systemImage: "calendar",
                    value: CalendarDate.ledgerDate(draft.date).map { EntryText.day($0, today: shell.today) }
                        ?? draft.date, height: height)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("entryForm.date")
            EntryFieldRow.divider
            NavigationLink(value: EntryFormPage.account) {
                EntryFieldRow(
                    "Account", systemImage: expense ? "creditcard" : "wallet.bifold",
                    value: draft.accountId.flatMap(ledger.account(id:))?.name ?? "None", height: height)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("entryForm.account")
            if draft.foreignCurrency(home: ledger.currency) != nil {
                EntryFieldRow.divider
                EntryRateRow(
                    draft: draft, home: ledger.currency, state: rateState,
                    lastUsed: draft.currency.flatMap(CurrencyUsage(ledger).lastRate), height: height
                ) { overlay = .rate }
                .pennyShake(trigger: rateShake)
                .transition(.opacity)
            }
            if expense {
                EntryFieldRow.divider
                Button {
                    openSplit(model)
                } label: {
                    EntryFieldRow(
                        "Split", systemImage: "person.2", value: splitValue(draft, currency: currency),
                        emphasis: splitShare(draft, currency: currency), height: height)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("entryForm.split")
            }
            if isTwoColumn || !expense {
                EntryFieldRow.divider
                repeatRow(model, height: height)
            }
            if isTwoColumn, expense {
                EntryFieldRow.divider
                tripRow(model, height: height)
                // After Trip, as on `ipad-add-entry` (MAZ-277).
                if offersHousehold(model) {
                    EntryFieldRow.divider
                    householdRow(model, height: height)
                }
                EntryFieldRow.divider
                NavigationLink(value: EntryFormPage.details) {
                    EntryFieldRow(
                        "Receipt", systemImage: "receipt", value: draft.receipt == nil ? "Add" : "Attached",
                        chevron: true, height: height)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("entryForm.details")
            } else if expense {
                EntryFieldRow.divider
                NavigationLink(value: EntryFormPage.details) {
                    EntryFieldRow(
                        "Receipt, repeat, trip", systemImage: "ellipsis", value: detailsValue(draft), chevron: true,
                        height: height)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("entryForm.details")
            } else if !isTwoColumn {
                EntryFieldRow.divider
                noteRow(model, height: height)
            }
        }
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
    }

    /// Repeat: Never, Weekly, Monthly or Yearly for a new entry ("Monthly on the 15th"). An edit
    /// changes this entry only, so it says whether it came from a schedule.
    @ViewBuilder
    private func repeatRow(_ model: EntryFormModel, height: Double) -> some View {
        @Bindable var model = model
        if model.editor.isNew {
            Menu {
                RepeatPicker(selection: $model.editor.draft.frequency)
            } label: {
                EntryFieldRow(
                    "Repeat", systemImage: "repeat",
                    value: EntryText.repeats(model.draft.frequency, on: CalendarDate.ledgerDate(model.draft.date)),
                    chevron: true, height: height)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("entryForm.repeat")
        } else {
            EntryFieldRow(
                "Repeat", systemImage: "repeat",
                value: model.editor.original?.recurringId == nil ? "Doesn't repeat" : "From a schedule",
                height: height)
        }
    }

    /// iPad: the trip as a row, with the shared trips a new expense can go to below your own.
    private func tripRow(_ model: EntryFormModel, height: Double) -> some View {
        @Bindable var model = model
        let trips = ledger.trips.sorted { $0.startDate > $1.startDate }
        let shared = sharedTrips(model)
        return Menu {
            Picker("Trip", selection: $model.editor.draft.tripId) {
                Text("None").tag(String?.none)
                ForEach(trips, id: \.id) { trip in Text(trip.name).tag(String?.some(trip.id)) }
            }
            if !shared.isEmpty {
                Section("Shared") {
                    ForEach(shared) { household in
                        Button("\(household.name) · \(household.memberCount) people") {
                            pendingHousehold = .some(household.id)
                            applyHousehold(model)
                        }
                    }
                }
            }
        } label: {
            EntryFieldRow(
                "Trip", systemImage: "airplane", value: model.draft.tripId.flatMap(ledger.trip(id:))?.name ?? "None",
                chevron: true, height: height)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("entryForm.trip")
    }

    /// Household: Personal, or a household or shared trip to split a new expense with. On iPad it
    /// follows Trip in the details; on iPhone it is in More details (`iphone-entry-extras`). It
    /// opens the Split view, as the Split row does: where it goes is chosen under Add to.
    private func householdRow(_ model: EntryFormModel, height: Double) -> some View {
        Button {
            openSplit(model)
        } label: {
            EntryFieldRow("Household", systemImage: "house", value: "Personal", chevron: true, height: height)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose a household to split this expense with")
        .accessibilityIdentifier("entryForm.household")
    }

    /// iPhone income and investments: the note typed in its row ("Note · Optional").
    private func noteRow(_ model: EntryFormModel, height: Double) -> some View {
        @Bindable var model = model
        return HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .foregroundStyle(PennyColor.secondaryLabel)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text("Note").foregroundStyle(PennyColor.label)
            TextField("Optional", text: $model.editor.draft.note)
                .focused($noteFocused)
                .submitLabel(.done)
                .multilineTextAlignment(.trailing)
                .foregroundStyle(PennyColor.secondaryLabel)
                .accessibilityLabel("Note")
                .accessibilityIdentifier("entryForm.note")
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(minHeight: height)
    }

    /// iPad: the note as a field under the details, as on `ipad-add-entry`.
    private func noteField(_ model: EntryFormModel) -> some View {
        @Bindable var model = model
        return TextField("Anything you'd like to remember", text: $model.editor.draft.note, axis: .vertical)
            .lineLimit(2...6)
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 70, alignment: .topLeading)
            .background(
                PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
            )
            .accessibilityLabel("Note")
            .accessibilityIdentifier("entryForm.note")
    }

    /// A new expense, not on a personal trip, with a household to go to.
    private func offersHousehold(_ model: EntryFormModel) -> Bool {
        guard let scope, !scope.households.isEmpty, model.editor.isNew else { return false }
        return model.draft.kind == .expense && model.draft.tripId == nil
    }

    /// The shared trips More details › Trip offers a new expense (MAZ-180), newest first. Like
    /// Split's Add to, only while adding, with the households read.
    private func sharedTrips(_ model: EntryFormModel) -> [WireHousehold] {
        guard let scope, model.editor.isNew, model.draft.kind == .expense else { return [] }
        return scope.sharedTrips
    }

    /// After the Split sheet: a household hands what was typed, and the split chosen there, to the
    /// shared form. Nothing is kept here, so the draft can't come back as a second copy.
    private func applyHousehold(_ model: EntryFormModel) {
        split = nil
        guard let choice = pendingHousehold else { return }
        pendingHousehold = nil
        let shared = pendingShared
        pendingShared = nil
        guard let id = choice, let scope else { return }
        closing = true
        shell.drafts.discard(mode)
        var handoff = EntryHandoff(model.draft, ledger: ledger)
        handoff.shared = shared
        scope.choose(id, handoff)
    }

    /// The households and shared trips Split's Add to offers: none for an edit, income, an
    /// expense on a personal trip, or an account without households.
    private func splitTargets(_ model: EntryFormModel) -> [WireHousehold] {
        guard offersHousehold(model), let scope else { return [] }
        return SplitText.ordered(scope.households)
    }

    /// Opens the Split view on the draft as it stands: its total in the currency typed, and the
    /// personal split it has.
    private func openSplit(_ model: EntryFormModel) {
        let draft = model.draft
        let code = draft.currency ?? ledger.currency.rawValue
        let next = SplitModel(amount: try? Currencies.parseAmount(draft.amount, currency: code), currency: code)
        next.setPersonal(draft.split, input: draft.shareInput)
        split = next
        overlay = .split
    }

    /// What a household's shared expense starts from when it's chosen in the Split view.
    private func splitSeed(_ model: EntryFormModel) -> SplitModel.Seed {
        let draft = model.draft
        return SplitModel.Seed(
            date: CalendarDate.ledgerDate(draft.date) ?? shell.today,
            category: ledger.category(id: draft.categoryId).map(WireSharedCategory.init) ?? .other,
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines), accountId: draft.accountId,
            home: ledger.currency.rawValue,
            homeRate: draft.rate.map {
                RateChoice(rate: $0, status: draft.rateStatus ?? .edited, date: draft.rateDate)
            })
    }

    /// Done in the Split view: Just me keeps the split on this draft; a household takes the
    /// expense once the sheet has gone (`applyHousehold`).
    private func applySplit(_ split: SplitModel, model: EntryFormModel) {
        if let id = split.target, let shared = split.householdDraft {
            pendingHousehold = .some(id)
            pendingShared = shared
        } else {
            model.editor.draft.split = split.personalSplit
            model.editor.draft.shareInput = split.personalShareInput
        }
        overlay = nil
    }

    private func splitValue(_ draft: EntryDraft, currency: String) -> String {
        guard draft.split != .full else { return "Just me" }
        guard let share = draft.previewShare(home: ledger.currency) else { return "Check the split" }
        if draft.split == .equal {
            return "\(draft.shareInput) ways · \(MoneyFormat.amount(share, currency: currency)) yours"
        }
        return "\(MoneyFormat.amount(share, currency: currency)) yours"
    }

    /// "$24.80", drawn in copper inside the Split row's value, as on the cards.
    private func splitShare(_ draft: EntryDraft, currency: String) -> String? {
        guard draft.split != .full, let share = draft.previewShare(home: ledger.currency) else { return nil }
        return MoneyFormat.amount(share, currency: currency)
    }

    private func detailsValue(_ draft: EntryDraft) -> String {
        var parts: [String] = []
        // An edit says where it stands with repeating (`iphone-edit-entry`: "Doesn't repeat").
        if let original = model?.editor.original, model?.editor.isNew == false {
            parts.append(original.recurringId == nil ? "Doesn't repeat" : "From a schedule")
        }
        if draft.kind == .expense, draft.receipt != nil { parts.append("Receipt") }
        if model?.editor.isNew == true, let frequency = draft.frequency { parts.append(EntryText.frequency(frequency)) }
        if draft.kind == .expense, let trip = draft.tripId.flatMap(ledger.trip(id:)) { parts.append(trip.name) }
        if !draft.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { parts.append("Note") }
        return parts.joined(separator: " · ")
    }

    // MARK: Actions

    private func save(_ model: EntryFormModel) {
        titleFocused = false
        // Save waits for a receipt upload: saving now would drop the receipt being sent.
        if upload?.isBusy == true {
            waitingForReceipt = true
            return
        }
        waitingForReceipt = false
        Task {
            guard let ledger = shell.workspace.load.ledger else { return }
            let saved = await model.save(in: ledger) { entry, isNew in
                EntrySummary.saved(entry, isNew: isNew, ledger: ledger)
            }
            if saved {
                finish(discard: true)
            } else if model.editor.failure?.rule == .missingRate {
                rateShake += 1
            }
        }
    }

    // MARK: Currencies (MAZ-151)

    /// The currency picker's choice: the amount keeps its digits (those beyond the new currency's
    /// minor units are dropped) and the rate is looked up again.
    private func chooseCurrency(_ code: String, model: EntryFormModel) {
        withAnimation(.snappy) {
            model.editor.draft.setCurrency(code, home: ledger.currency)
        }
        if model.draft.currency == nil { rateState = EntryRateState() }
    }

    /// Looks up the rate for the draft's currency and date. `apply` puts it on the draft (never
    /// over an edited rate); otherwise only the source and the published rate are read (an entry
    /// opened for editing keeps its rate). The old rate stays, dimmed, until the answer arrives.
    private func lookUpRate(_ model: EntryFormModel, apply: Bool) {
        guard let code = model.draft.foreignCurrency(home: ledger.currency),
            let date = CalendarDate.ledgerDate(model.draft.date)
        else {
            rateState.loading = false
            return
        }
        rateLookup += 1
        let lookup = rateLookup
        rateState.loading = true
        let home = ledger.currency
        Task {
            let result = await shell.rates.lookup(code, home: home, date: date)
            guard lookup == rateLookup, model.draft.currency == code else { return }
            rateState.loading = false
            switch result {
            case .found(let choice, let source):
                rateState.source = source
                rateState.published = choice
                rateState.off = false
                rateState.unavailable = false
                if apply { withAnimation(.snappy) { model.editor.draft.applyRate(choice) } }
            case .off:
                rateState = EntryRateState(off: true)
                if apply, model.draft.rateStatus != .edited { clearRate(model) }
            case .unavailable:
                rateState = EntryRateState(unavailable: true)
                if apply, model.draft.rateStatus != .edited { clearRate(model) }
            }
        }
    }

    /// A looked-up rate for another day or currency no longer applies.
    private func clearRate(_ model: EntryFormModel) {
        guard model.draft.rate != nil, model.draft.rateStatus != .edited else { return }
        let date = CalendarDate.ledgerDate(model.draft.date)
        // A provisional or published rate for the same date stays (offline: the kept one).
        if model.draft.rateStatus == .published, model.draft.rateDate == date { return }
        model.editor.draft.rate = nil
        model.editor.draft.rateStatus = nil
        model.editor.draft.rateDate = nil
    }

    private func close(_ model: EntryFormModel) {
        if model.editor.isDirty, !model.editor.isSaved {
            confirmClose = true
        } else {
            finish(discard: true)
        }
    }

    /// Closes the sheet; `discard` drops the draft, otherwise it is kept for next time.
    private func finish(discard: Bool) {
        closing = discard
        if discard { shell.drafts.discard(mode) }
        dismissSheet()
    }

    private func dismissSheet() {
        if case .edit = mode {
            shell.editingEntry = nil
        } else {
            shell.route.isAddEntryPresented = false
        }
        dismiss()
    }
}

/// The toolbar Save: a tinted check, or a labelled capsule ("Add expense") on iPad, and a
/// spinner while saving (it can't be tapped twice). ⌘↩ saves.
struct EntrySaveButton: View {
    let saving: Bool
    /// The capsule's label; nil draws the check.
    var title: String?
    /// Drawn as disabled (grey) while something is missing that the person must add first (an
    /// entry in another currency without a rate, MAZ-151); a tap still refuses with the reason.
    var waiting = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if saving {
                ProgressView()
            } else if let title {
                Text(title).fontWeight(.semibold)
            } else {
                Label("Save", systemImage: "checkmark")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(waiting ? PennyColor.fill : PennyColor.tint)
        .foregroundStyle(waiting ? PennyColor.tertiaryLabel : Color.white)
        .disabled(saving)
        .keyboardShortcut(.return, modifiers: .command)
        .accessibilityLabel(saving ? "Saving" : (title ?? "Save"))
        .accessibilityHint(waiting ? "Enter the exchange rate first" : "")
        .accessibilityIdentifier("entryForm.save")
    }
}

/// The iPad form's keyboard shortcuts, under the sheet (`ipad-add-entry`): ⌘↩ Add, esc
/// Cancel, ⇥ Next field.
struct EntryShortcutFooter: View {
    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 16) {
                // Text presentation, so ↩ never draws as an emoji key.
                shortcut(["⌘", "\u{21A9}\u{FE0E}"], "Add")
                shortcut(["esc"], "Cancel")
                shortcut(["⇥"], "Next field")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 26)
            .padding(.top, 12)
            .padding(.bottom, 18)
        }
        .background(PennyColor.background)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Command Return adds, Escape cancels, Tab moves to the next field")
        .accessibilityIdentifier("entryForm.shortcuts")
    }

    private func shortcut(_ keys: [String], _ title: String) -> some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(PennyColor.label)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            Text(title).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
        }
    }
}

/// The typed amount, large, with the kind's sign and color. Shows what was typed (so "12."
/// stays visible while typing) with the locale's decimal separator, and the copper caret
/// while the keypad types into it.
struct AmountDisplay: View {
    let text: String
    let kind: EntryKind
    /// The currency's symbol, as `CurrencyText.symbol` writes it ("€", "US$").
    let symbol: String
    var caret = false
    @ScaledMetric(relativeTo: .largeTitle) private var caretHeight = 50.0

    var body: some View {
        // Grouped as it is typed (MAZ-180): "+$3,200.00", never "+$3200.00".
        let typed = text.isEmpty ? "0" : MoneyFormat.typed(text)
        let sign = kind == .income ? "+" : ""
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text(sign + symbol).foregroundStyle(Self.signStyle(kind)).pennyCrossfade(symbol, duration: .quick)
            Text(typed).foregroundStyle(text.isEmpty ? PennyColor.tertiaryLabel : EntryText.meaning(kind).color)
            if caret {
                RoundedRectangle(cornerRadius: 2)
                    .fill(PennyColor.tint)
                    .frame(width: 3, height: caretHeight)
                    .alignmentGuide(.firstTextBaseline) { $0.height - 6 }
                    .padding(.leading, 3)
                    .accessibilityHidden(true)
            }
        }
        .modifier(HeroAmountFont())
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .contentShape(Rectangle())
    }

    /// The sign and currency symbol: the amount's meaning color, faded, as on the cards
    /// (`$` in faded label color for an expense, `+$` in faded green for income).
    static func signStyle(_ kind: EntryKind) -> Color {
        EntryText.meaning(kind).color.opacity(kind == .income ? 0.45 : 0.4)
    }

    static func symbol(_ code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }
}

/// The decimal keypad under the iPhone form (design-kit `Keypad`): raised digit keys, and the
/// separator and delete as ghost keys, as on the cards.
struct AmountKeypad: View {
    let press: (AmountInput.Key) -> Void
    @ScaledMetric(relativeTo: .title2) private var height = 47.0
    @ScaledMetric(relativeTo: .title2) private var size = 25.0

    var body: some View {
        let separator = Locale.current.decimalSeparator ?? "."
        Grid(horizontalSpacing: 7, verticalSpacing: 7) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(1...3, id: \.self) { column in
                        let digit = row * 3 + column
                        key("\(digit)", id: "\(digit)") { press(.digit(digit)) }
                    }
                }
            }
            GridRow {
                key(separator, id: "separator", label: "Decimal separator", ghost: true) { press(.separator) }
                key("0", id: "0") { press(.digit(0)) }
                key("", id: "delete", systemImage: "chevron.left", label: "Delete", ghost: true) { press(.delete) }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(PennyColor.secondarySurface)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Amount keypad")
    }

    private func key(
        _ title: String, id: String, systemImage: String? = nil, label: String? = nil, ghost: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Group {
                if let systemImage { Image(systemName: systemImage) } else { Text(title) }
            }
            .font(.system(size: size))
            .foregroundStyle(PennyColor.label)
            .frame(maxWidth: .infinity, minHeight: max(height, Metrics.minTouchTarget))
            .background {
                if !ghost {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(PennyColor.surface)
                        .shadow(color: .black.opacity(0.12), radius: 0, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
        .accessibilityIdentifier("keypad.\(id)")
    }
}

/// A labeled row in the entry form, with the cards' `.opt` metrics (46pt, 16pt type, a 20pt
/// icon): icon, title, the selected value, and a chevron when it opens a page or a menu.
struct EntryFieldRow: View {
    let title: String
    let systemImage: String
    let value: String
    /// Part of `value` drawn in copper ("$24.80" in "3 ways · $24.80 yours").
    let emphasis: String?
    let chevron: Bool
    let height: Double

    init(
        _ title: String, systemImage: String, value: String, emphasis: String? = nil, chevron: Bool = false,
        height: Double = ControlSize.compactRow
    ) {
        self.title = title
        self.systemImage = systemImage
        self.value = value
        self.emphasis = emphasis
        self.chevron = chevron
        self.height = height
    }

    /// The separator between rows, inset to the title as on the cards.
    static var divider: some View { Divider().padding(.leading, 44) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(PennyColor.secondaryLabel)
                .frame(width: 20)
                .accessibilityHidden(true)
            // The title takes its width first; a long value truncates instead (`iphone-edit-entry`).
            Text(title).foregroundStyle(PennyColor.label).layoutPriority(1)
            Spacer(minLength: 8)
            Text(Self.styled(value, emphasis: emphasis))
                .foregroundStyle(PennyColor.secondaryLabel)
                .lineLimit(1)
                .multilineTextAlignment(.trailing)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .accessibilityHidden(true)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(minHeight: height)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    static func styled(_ value: String, emphasis: String?) -> AttributedString {
        var text = AttributedString(value)
        if let emphasis, !emphasis.isEmpty, let range = text.range(of: emphasis) {
            text[range].foregroundColor = PennyColor.tintText
            text[range].font = .callout.weight(.semibold)
        }
        return text
    }
}

/// The most used categories of the entry's kind as chips, the selected one always visible,
/// and a More chip that opens every category.
struct EntryCategoryChips: View {
    let kind: EntryKind
    @Binding var selection: String
    let ledger: Ledger
    /// Wraps the chips onto more lines instead of scrolling them (the two-column iPad form).
    var wraps = false
    let more: () -> Void

    var body: some View {
        Group {
            if wraps {
                ChipFlow(spacing: 8) { chips }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) { chips }
                        .padding(.vertical, 2)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Category")
    }

    @ViewBuilder private var chips: some View {
        ForEach(Self.chips(kind: kind, selection: selection, ledger: ledger), id: \.id) { category in
            chip(category)
        }
        Button(action: more) {
            Group {
                // The wrapped iPad chips label it "All", as on `ipad-add-entry`.
                if wraps {
                    Label("All", systemImage: "ellipsis")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                } else {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold))
                }
            }
            .foregroundStyle(PennyColor.label)
            .frame(minWidth: Metrics.minTouchTarget, minHeight: Metrics.minTouchTarget)
            .background(PennyColor.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("All categories")
        .accessibilityIdentifier("entryForm.moreCategories")
    }

    /// The three most used categories, with the selected one first when it isn't among them.
    static func chips(kind: EntryKind, selection: String, ledger: Ledger) -> [LedgerCategory] {
        var chips = Array(ledger.categoriesByUse(kind).prefix(3))
        if !chips.contains(where: { $0.id == selection }), let selected = ledger.category(id: selection),
            selected.kind == kind
        {
            chips.insert(selected, at: 0)
        }
        return chips
    }

    private func chip(_ category: LedgerCategory) -> some View {
        let selected = category.id == selection
        let color = EntryText.color(category, id: category.id)
        return Button {
            selection = category.id
        } label: {
            Label(category.name, systemImage: EntryText.symbol(category))
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: Metrics.minTouchTarget)
                .foregroundStyle(selected ? Color.white : PennyColor.label)
                .background(selected ? color : PennyColor.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("entryForm.category.\(category.id)")
    }
}

/// The iPad Add entry sheet's size (`ipad-add-entry`, MAZ-182): a centered form sheet wide
/// enough for two columns and shorter than a page. Every regular-width iPad window is at least
/// 744 points wide and tall, so it always fits; iPhone ignores it.
struct EntrySheetSizing: PresentationSizing {
    static let width: Double = 700
    static let height: Double = 620

    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        ProposedViewSize(width: Self.width, height: Self.height)
    }
}

/// Lays chips out left to right, starting a new line when the next one doesn't fit.
struct ChipFlow: Layout {
    var spacing: CGFloat = 8

    struct Row: Equatable {
        var indices: [Int]
        var width: CGFloat
        var height: CGFloat
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = Self.rows(subviews.map { $0.sizeThatFits(.unspecified) }, width: proposal.width, spacing: spacing)
        let widest = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in Self.rows(sizes, width: bounds.width, spacing: spacing) {
            var x = bounds.minX
            for index in row.indices {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += row.height + spacing
        }
    }

    /// The subviews on each line, for a container `width` wide (nil: one line).
    static func rows(_ sizes: [CGSize], width: CGFloat?, spacing: CGFloat) -> [Row] {
        var rows: [Row] = []
        for (index, size) in sizes.enumerated() {
            if var last = rows.last, width.map({ last.width + spacing + size.width <= $0 }) ?? true {
                last.indices.append(index)
                last.width += spacing + size.width
                last.height = max(last.height, size.height)
                rows[rows.count - 1] = last
            } else {
                rows.append(Row(indices: [index], width: size.width, height: size.height))
            }
        }
        return rows
    }
}
