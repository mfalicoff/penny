import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// New trip and Edit trip (`trip-form`, card `iphone-trip-form`, MAZ-76). A personal trip is
/// saved to the ledger on this device, so it works offline; Share with others creates a shared
/// trip on the server instead (you're its organizer; invite from People). The organizer of a
/// shared trip edits its name and dates here. A personal trip with no entries can be deleted.
/// Refusals point at the field and keep everything typed. As on the card (MAZ-249): the name with
/// no header, Starts, Ends and Currency (locked) with their glyphs, and the people you share with.
struct TripFormSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @State private var model: TripFormModel?
    @State private var confirmDelete = false
    @State private var choosingCurrency = false
    @FocusState private var nameFocused: Bool

    let target: TripFormModel.Target
    /// Entries on the personal trip: Delete trip is refused while there are any.
    let expenseCount: Int
    let onSaved: (TripFormModel.Saved) -> Void

    init(target: TripFormModel.Target, expenseCount: Int, onSaved: @escaping (TripFormModel.Saved) -> Void) {
        self.target = target
        self.expenseCount = expenseCount
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    form(model)
                } else {
                    Color.clear
                }
            }
            .scrollContentBackground(.hidden)
            .background(PennyColor.background)
            .inlineNavigationTitle()
            .pennySolidBars()
        }
        .onAppear { if model == nil { model = TripFormModel(target: target, today: shell.today) } }
        .interactiveDismissDisabled(model?.isSaving ?? false)
        .accessibilityIdentifier("screen.tripForm")
    }

    private var currency: Currency { shell.workspace.load.ledger?.currency ?? .cad }

    @ViewBuilder
    private func form(_ model: TripFormModel) -> some View {
        @Bindable var model = model
        Form {
            if let failure = model.failure {
                Section {
                    StatusBanner(tone: .error, title: "Nothing was saved", message: failure)
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                .accessibilityIdentifier("tripForm.error")
            }
            Section {
                TextField("Trip name", text: $model.draft.name)
                    .font(.title2.weight(.semibold))
                    .nameEntry()
                    .focused($nameFocused)
                    .submitLabel(.done)
                    .accessibilityIdentifier("tripForm.name")
                if let problem = model.problems[.name] {
                    Text(problem).font(.footnote).foregroundStyle(PennyColor.danger)
                        .accessibilityIdentifier("tripForm.nameProblem")
                }
            }
            Section {
                DatePicker(
                    selection: Binding(
                        get: { DayText.date(model.draft.startDate) },
                        set: { model.draft.startDate = CalendarDate($0) }),
                    in: DayText.date(.earliest)...DayText.date(.latest), displayedComponents: .date
                ) {
                    TripFormLabel("Starts", systemImage: "calendar")
                }
                .accessibilityIdentifier("tripForm.start")
                DatePicker(
                    selection: Binding(
                        get: { DayText.date(model.draft.endDate) },
                        set: { model.draft.endDate = CalendarDate($0) }),
                    in: DayText.date(.earliest)...DayText.date(.latest), displayedComponents: .date
                ) {
                    TripFormLabel("Ends", systemImage: "calendar")
                }
                .accessibilityIdentifier("tripForm.end")
                if let problem = model.problems[.endDate] ?? model.problems[.startDate] {
                    Text(problem).font(.footnote).foregroundStyle(PennyColor.danger)
                        .accessibilityIdentifier("tripForm.dateProblem")
                }
                currencyRow(model)
            } header: {
                Text("When").cardSectionHeader()
            } footer: {
                Text(TripText.currencyNote(model.currency(home: currency), shared: model.savesShared))
                    .accessibilityIdentifier("tripForm.currencyNote")
            }
            people(model)
            if case .personal = target {
                Section {
                    Button("Delete trip", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        .disabled(expenseCount > 0 || model.isSaving)
                        .accessibilityIdentifier("tripForm.delete")
                } footer: {
                    if let note = TripFormModel.deleteNote(expenseCount: expenseCount) {
                        Text(note).accessibilityIdentifier("tripForm.deleteNote")
                    }
                }
            }
        }
        .navigationTitle(model.title)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", systemImage: "xmark") { dismiss() }
                    .neutralToolbarGlyph()
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("tripForm.close")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(model.saveTitle, systemImage: "checkmark") { Task { await save(model) } }
                    .disabled(model.isSaving)
                    .accessibilityIdentifier("tripForm.save")
            }
        }
        .sheet(isPresented: $choosingCurrency) {
            CurrencyPickerSheet(
                selection: model.currency(home: currency), home: currency.rawValue,
                recent: shell.workspace.load.ledger.map { CurrencyUsage($0).uses.map(\.code) } ?? []
            ) { code in
                model.currency = code == currency.rawValue ? nil : code
            }
        }
        .confirmationDialog(
            "Delete \(model.draft.trimmedName.isEmpty ? "this trip" : model.draft.trimmedName)?",
            isPresented: $confirmDelete, titleVisibility: .visible
        ) {
            Button("Delete trip", role: .destructive) { Task { await delete(model) } }
            Button("Keep trip", role: .cancel) {}
        } message: {
            Text("The trip goes away on every device. It has no entries, so nothing else changes.")
        }
        .onAppear { if model.isNew { nameFocused = true } }
    }

    /// `iphone-trip-form-currency` (MAZ-151 phase 2): the trip's currency ("EUR Euro ›"), which opens
    /// the currency picker. A shared trip's balances use it, so it can't change once it's shared.
    @ViewBuilder
    private func currencyRow(_ model: TripFormModel) -> some View {
        let code = model.currency(home: currency)
        let name = Currencies.info(code)?.name ?? ""
        if model.currencyIsLocked {
            LabeledContent {
                HStack(spacing: 5) {
                    Text(code).fontWeight(.semibold).foregroundStyle(PennyColor.label)
                    Text(name).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    Image(systemName: "lock").imageScale(.small).foregroundStyle(PennyColor.secondaryLabel)
                }
            } label: {
                TripFormLabel("Currency", systemImage: "banknote")
            }
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(code), can't be changed")
            .accessibilityIdentifier("tripForm.currency")
        } else {
            Button {
                choosingCurrency = true
            } label: {
                HStack(spacing: 8) {
                    TripFormLabel("Currency", systemImage: "banknote").foregroundStyle(PennyColor.label)
                    Spacer(minLength: 8)
                    Text(code).fontWeight(.semibold).foregroundStyle(PennyColor.label)
                    Text(name).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                        .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.isSaving)
            .accessibilityElement(children: .combine)
            .accessibilityValue("\(code), \(name)")
            .accessibilityHint("Choose the trip's currency")
            .accessibilityIdentifier("tripForm.currency")
        }
    }

    @ViewBuilder
    private func people(_ model: TripFormModel) -> some View {
        @Bindable var model = model
        switch target {
        case .new:
            Section {
                Toggle(isOn: $model.share) {
                    TripFormLabel("Share with others", systemImage: "person.2")
                }
                .tint(PennyColor.tint)
                .disabled(!shell.trips.isAvailable || model.isSaving)
                .accessibilityIdentifier("tripForm.share")
                if model.share {
                    LabeledContent {
                        Text("Organizer").foregroundStyle(PennyColor.secondaryLabel)
                    } label: {
                        HStack(spacing: 10) {
                            Monogram(
                                face: shell.accountFace,
                                size: 30)
                            Text("You")
                        }
                    }
                    .accessibilityElement(children: .combine)
                    // Invites need the trip on the server, so the code comes from People once it's saved.
                    LabeledContent {
                        Text("after saving").font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "person.badge.plus").foregroundStyle(PennyColor.tint)
                                .frame(width: 24)
                            Text("Invite with a code").fontWeight(.semibold).foregroundStyle(PennyColor.tintText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("People").cardSectionHeader()
            } footer: {
                Text(shareNote(model))
            }
        case .shared:
            Section {
            } footer: {
                Text(
                    "Only you, the organizer, can change the name and dates. Changing them never moves an expense "
                        + "or changes anyone's share.")
            }
        case .personal(let trip):
            if trip.sharedHouseholdId != nil {
                Section {
                } footer: {
                    Text("This trip was shared. Its expenses here stay private to you.")
                }
            }
        }
    }

    private func shareNote(_ model: TripFormModel) -> String {
        if !shell.trips.isAvailable { return "The demo can't share trips. Only you see a personal trip." }
        return model.share
            ? "Everyone in a shared trip sees its shared expenses and their own share. Anything you added before "
                + "sharing stays private to you."
            : "Only you see a personal trip. You can share it later; what you add before sharing stays private."
    }

    private func save(_ model: TripFormModel) async {
        let shell = self.shell
        let saved = await model.save(
            commit: { change, summary in await shell.commit(change, summary: summary) }, trips: shell.trips,
            currency: currency)
        if let saved {
            if case .shared(let household) = saved, case .shared = target {
                shell.households.update(household)
            }
            Task { await shell.refreshShared() }
            onSaved(saved)
            dismiss()
        } else if model.problems[.name] != nil {
            nameFocused = true
        }
    }

    private func delete(_ model: TripFormModel) async {
        let shell = self.shell
        if let saved = await model.delete(commit: { change, summary in await shell.commit(change, summary: summary) }) {
            onSaved(saved)
            dismiss()
        }
    }
}

/// Share trip (`share-personal-trip`, MAZ-76): a shared trip with the same name and dates,
/// linked to this personal trip. What the personal trip already has stays private: it is never
/// sent, and shows only to you under Only you. If the link can't be kept on this device, the new
/// shared trip is archived again, so nothing is left half done.
struct ShareTripSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let trip: Trip
    let expenseCount: Int
    let currency: Currency
    let onShared: (WireHousehold) -> Void

    @State private var working = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Share \(trip.name)?")
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    if let failure {
                        StatusBanner(tone: .error, title: "Not shared", message: failure)
                            .padding(.top, 16)
                            .accessibilityIdentifier("shareTrip.error")
                    }
                    VStack(alignment: .leading, spacing: 22) {
                        point(
                            "person.badge.plus", "A shared trip with the same name and dates",
                            "You're the organizer and invite people with a code. It uses \(trip.currency ?? currency.rawValue)."
                        )
                        point(
                            "lock", privateTitle, "What you added before sharing is shown only to you, under Only you."
                        )
                        .accessibilityIdentifier("shareTrip.private")
                        point(
                            "calendar", "Balances add up across the whole trip",
                            "Expenses from every month, before or during the trip, count toward one balance.")
                    }
                    .padding(.top, 26)
                    .padding(.horizontal, 8)
                }
                .padding(.horizontal, 18)
            }
            // `iphone-trip-share`: Share trip and the note pinned to the bottom of the sheet.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 14) {
                    PinnedSheetButton(
                        title: "Share trip", working: working, enabled: !working, background: PennyColor.surface
                    ) {
                        Task { await share() }
                    }
                    .accessibilityIdentifier("shareTrip.confirm")
                    Text("Sharing needs a connection. Nothing is sent until you choose Share trip.")
                        .font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 30)
                }
                .padding(.bottom, 8)
                .background(PennyColor.surface)
            }
            .background(PennyColor.surface)
            .navigationTitle("Share \(trip.name)?")
            .toolbar(removing: .title)
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .neutralToolbarGlyph()
                        .disabled(working)
                        .accessibilityIdentifier("shareTrip.close")
                }
            }
        }
        .presentationDetents([.fraction(0.68), .large])
        .presentationBackground(PennyColor.surface)
        .interactiveDismissDisabled(working)
        .accessibilityIdentifier("screen.shareTrip")
    }

    private var privateTitle: String {
        switch expenseCount {
        case 0: "Nothing to move"
        case 1: "Your 1 expense stays private"
        default: "Your \(expenseCount) expenses stay private"
        }
    }

    /// A point with its copper icon on a tinted tile, as on the card.
    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(PennyColor.tint)
                .frame(width: 40, height: 40)
                .background(
                    PaletteToken.tintSoft.value.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold))
                Text(detail).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func share() async {
        guard !working else { return }
        working = true
        defer { working = false }
        failure = nil
        let shell = self.shell
        let outcome = await shell.trips.share(trip, currency: currency) { change, summary in
            await shell.commit(change, summary: summary)
        }
        switch outcome {
        case .shared(let household):
            Task { await shell.refreshShared() }
            onShared(household)
            dismiss()
        case .refused(let refused):
            failure = refused.message
        case .undone(let saveFailure):
            failure =
                "Penny couldn't link the trip on this device, so the shared trip was removed again and nothing "
                + "changed. \(saveFailure.message)"
        case .leftBehind(let household, _):
            failure =
                "\(household.name) was created as a shared trip, but Penny couldn't link it to your trip or remove "
                + "it again. Open it from Trips and archive it from People before sharing again."
        }
    }
}

/// A trip form row's label with its leading glyph in the secondary color (`iphone-trip-form`).
private struct TripFormLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(PennyColor.secondaryLabel).frame(width: 24)
                .accessibilityHidden(true)
            Text(title)
        }
    }
}
