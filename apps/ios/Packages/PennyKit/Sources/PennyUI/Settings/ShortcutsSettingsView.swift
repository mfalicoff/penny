import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Settings › Shortcuts (`iphone-shortcuts-settings`, `ipad-shortcuts-settings`, MAZ-291): how to
/// set up the Apple Pay automation, the cards and the account each one's purchases get, and the
/// default category for a merchant not added before. The mapping lives on the server (every
/// device and the web read it); editing it needs a connection.
struct ShortcutsSettingsView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.openURL) private var openURL
    @State private var editing: CardRequest?
    @State private var choosingCategory = false
    @State private var categoryId = ""

    struct CardRequest: Identifiable {
        /// The card being edited; nil for a new one.
        let original: WireCardAccount?
        /// A card name seen in purchases, for Set up.
        var suggested: String?
        var id: String { original?.card ?? "new:\(suggested ?? "")" }
    }

    var body: some View {
        let inbox = shell.purchaseInbox
        let ledger = shell.workspace.load.ledger
        List {
            CardSection("Apple Pay") {
                VStack(alignment: .leading, spacing: 14) {
                    step(1, "In Shortcuts, open **Automation** and tap **New Automation**.")
                    step(2, "Choose **Transaction**, pick your cards and **Run Immediately**.")
                    step(3, "Add Penny's **Capture purchase** action. It fills in the merchant, amount and card.")
                    PennyButton("Open Shortcuts", systemImage: "square.2.layers.3d", role: .secondary) {
                        if let url = URL(string: "shortcuts://") { openURL(url) }
                    }
                    .accessibilityIdentifier("shortcuts.open")
                    .padding(.top, 4)
                }
                .padding(.vertical, 8)
            } footer: {
                // A stack, so the note stays its own element (a footer's texts read as one).
                VStack(alignment: .leading, spacing: 12) {
                    Text("Each tap saves a purchase to your Inbox without asking anything. You review it later.")
                    if let captureProblem = inbox.captureProblem {
                        Self.problemText(captureProblem)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("shortcuts.captureProblem")
                    }
                }
            }
            CardSection("Cards") {
                ForEach(inbox.cards, id: \.card) { card in
                    Button {
                        editing = CardRequest(original: card)
                    } label: {
                        HStack {
                            Label {
                                Text(verbatim: card.card).lineLimit(1)
                            } icon: {
                                Image(systemName: "creditcard")
                            }
                            Spacer()
                            Text(verbatim: ledger?.account(id: card.accountId)?.name ?? "No account")
                                .foregroundStyle(PennyColor.secondaryLabel)
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                                .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cardSettingsRow()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("shortcuts.card.\(Self.cardID(card.card))")
                }
                ForEach(inbox.unmappedCards, id: \.self) { name in
                    Button {
                        editing = CardRequest(original: nil, suggested: name)
                    } label: {
                        HStack {
                            Label {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: name).lineLimit(1)
                                    Text("Seen in a purchase, no account yet").font(.footnote)
                                        .foregroundStyle(PennyColor.secondaryLabel)
                                }
                            } icon: {
                                Image(systemName: "creditcard")
                            }
                            Spacer()
                            Text("Set up").font(.body.weight(.semibold)).foregroundStyle(PennyColor.tintText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .cardSettingsRow()
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("shortcuts.seen.\(Self.cardID(name))")
                }
                Button {
                    editing = CardRequest(original: nil)
                } label: {
                    Label("Add card", systemImage: "plus")
                        .labelStyle(AddCardLabelStyle())
                        .foregroundStyle(PennyColor.tintText)
                }
                .cardSettingsRow()
                .accessibilityIdentifier("shortcuts.addCard")
            } footer: {
                Text("A purchase gets the account of its card. A card that isn't here saves with no account.")
            }
            .disabled(!inbox.isAvailable)
            Section {
                Button {
                    categoryId = inbox.defaultCategoryId ?? ""
                    choosingCategory = true
                } label: {
                    HStack {
                        Label("Default category", systemImage: "tag")
                        Spacer()
                        Text(verbatim: defaultCategoryName(ledger)).foregroundStyle(PennyColor.secondaryLabel)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .cardSettingsRow()
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("shortcuts.defaultCategory")
            } footer: {
                Text(
                    "For a merchant you haven’t added before. Siri (“Add an expense in Penny”) adds entries right away, not to the Inbox."
                )
                if !inbox.isAvailable { Text("\n\(PurchaseText.offline)") }
            }
        }
        .labelStyle(.settingsRow)
        .insetGroupedList()
        .background(PennyColor.background)
        .navigationTitle("Shortcuts")
        .toolbarTitleDisplayModeInline()
        .task {
            await inbox.reloadLocal()
            await inbox.refreshCards()
            if inbox.list(.toReview).isEmpty { await inbox.refresh(.toReview) }
        }
        .sheet(item: $editing) { request in
            if let ledger {
                CardSheet(request: request, ledger: ledger) { editing = nil }
                    .environment(shell)
            }
        }
        .sheet(isPresented: $choosingCategory) {
            if let ledger {
                EntryCategoryPickerSheet(kind: .expense, selection: $categoryId, ledger: ledger) {
                    choosingCategory = false
                }
                .environment(shell)
            }
        }
        .onChange(of: categoryId) { _, id in
            guard choosingCategory, !id.isEmpty, id != inbox.defaultCategoryId else { return }
            Task { await inbox.setDefaultCategory(id) }
        }
        .accessibilityIdentifier("screen.shortcuts")
    }

    /// The chosen default, else what Penny falls back to (the first expense category).
    private func defaultCategoryName(_ ledger: Ledger?) -> String {
        guard let ledger else { return "" }
        if let id = shell.purchaseInbox.defaultCategoryId, let category = ledger.category(id: id) {
            return category.name
        }
        return ledger.categories.first { $0.kind == .expense }?.name ?? "None"
    }

    private func step(_ number: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.semibold))
                .frame(width: 28, height: 28)
                .background(PennyColor.fill, in: Circle())
                .accessibilityHidden(true)
            Text(text).font(.body).foregroundStyle(PennyColor.label).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Capture purchase is silent while paying, so a capture that saved nothing is told here.
    static func problemText(_ problem: CaptureProblem) -> Text {
        let when = problem.at.formatted(date: .abbreviated, time: .shortened)
        let text = Text("**The last capture saved nothing** (\(when)). \(problem.message)")
        // What the automation gave for the amount, so the owner can tell us the exact text (MAZ-291).
        guard let received = problem.received else { return text }
        return Text("\(text)\nReceived: \(received.description)")
    }

    /// An identifier for a card name: its letters and digits, lower case.
    static func cardID(_ name: String) -> String {
        String(name.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }
}

/// The Add card row's copper plus, in the place of a row's tile.
private struct AddCardLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.font(.body.weight(.semibold)).frame(width: 30)
            configuration.title
        }
    }
}

/// Add card (`iphone-shortcuts-card-add`) and a card's own sheet (`iphone-shortcuts-card-edit`):
/// the name as Wallet shows it, with the names purchases used as suggestions, and the account.
struct CardSheet: View {
    @Environment(ShellModel.self) private var shell
    let request: ShortcutsSettingsView.CardRequest
    let ledger: Ledger
    let close: () -> Void
    @State private var name: String
    @State private var accountId: String?
    @State private var problem: String?
    @State private var working = false
    @State private var confirmRemove = false
    @FocusState private var nameFocused: Bool

    init(request: ShortcutsSettingsView.CardRequest, ledger: Ledger, close: @escaping () -> Void) {
        self.request = request
        self.ledger = ledger
        self.close = close
        _name = State(initialValue: request.original?.card ?? request.suggested ?? "")
        _accountId = State(initialValue: request.original?.accountId)
    }

    private var isNew: Bool { request.original == nil }

    var body: some View {
        let seen = shell.purchaseInbox.unmappedCards
        NavigationStack {
            List {
                Section {
                    TextField("Card name", text: $name)
                        .focused($nameFocused)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("cardSheet.name")
                } header: {
                    Text("Card name").cardSectionHeader()
                } footer: {
                    if isNew {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(seen.isEmpty ? "As Wallet shows it." : "As Wallet shows it. Seen in your purchases:")
                            if !seen.isEmpty {
                                ChipFlow(spacing: 8) {
                                    ForEach(seen, id: \.self) { card in seenChip(card) }
                                }
                            }
                        }
                    }
                }
                Section {
                    ForEach(ledger.accounts, id: \.id) { account in
                        Button {
                            accountId = account.id
                        } label: {
                            HStack {
                                Label {
                                    Text(verbatim: account.name)
                                } icon: {
                                    Image(systemName: account.type == .credit ? "creditcard" : "wallet.bifold")
                                }
                                Spacer()
                                if accountId == account.id {
                                    Image(systemName: "checkmark").font(.body.weight(.semibold))
                                        .foregroundStyle(PennyColor.tint)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .cardSettingsRow()
                        .accessibilityAddTraits(accountId == account.id ? .isSelected : [])
                        .accessibilityIdentifier("cardSheet.account.\(account.id)")
                    }
                } header: {
                    Text("Account").cardSectionHeader()
                } footer: {
                    if let note = alsoNote { Text(verbatim: note) }
                    if ledger.accounts.isEmpty { Text("Add an account in Settings › Accounts first.") }
                    if let problem {
                        Text(problem).foregroundStyle(PennyColor.danger)
                            .accessibilityIdentifier("cardSheet.error")
                    }
                }
                if !isNew {
                    Section {
                        Button("Remove card", role: .destructive) { confirmRemove = true }
                            .frame(maxWidth: .infinity)
                            .disabled(working)
                            .accessibilityIdentifier("cardSheet.remove")
                    } footer: {
                        Text(
                            "Removing it doesn't change expenses you already added. New purchases with this card save with no account."
                        )
                    }
                }
            }
            .labelStyle(.settingsRow)
            .insetGroupedList()
            .background(PennyColor.background)
            .navigationTitle(isNew ? "Add card" : request.original?.card ?? "Card")
            .toolbarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", action: close)
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("cardSheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark") { Task { await save(accountId: accountId) } }
                        .disabled(working || accountId == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("cardSheet.save")
                }
            }
            .confirmationDialog("Remove this card?", isPresented: $confirmRemove, titleVisibility: .visible) {
                Button("Remove card", role: .destructive) { Task { await save(accountId: nil) } }
                    .accessibilityIdentifier("cardSheet.confirmRemove")
                Button("Cancel", role: .cancel) {}
            }
            .pennySolidBars()
        }
        .presentationDetents([.large])
        .onAppear { if isNew, name.isEmpty { nameFocused = true } }
        .accessibilityIdentifier("screen.cardSheet")
    }

    private func seenChip(_ card: String) -> some View {
        let selected = name == card
        return Button {
            name = card
        } label: {
            Label {
                Text(verbatim: card)
            } icon: {
                Image(systemName: "creditcard")
            }
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .foregroundStyle(selected ? PennyColor.background : PennyColor.label)
            .background(selected ? PennyColor.label : PennyColor.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("cardSheet.seen.\(ShortcutsSettingsView.cardID(card))")
    }

    /// "Esso, already in your Inbox with this card, gets Mastercard too."
    private var alsoNote: String? {
        guard let accountId, let account = ledger.account(id: accountId) else { return nil }
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !key.isEmpty else { return nil }
        let waiting = shell.purchaseInbox.toReview.filter { ($0.card ?? "").lowercased() == key }.map(\.merchant)
        guard !waiting.isEmpty else { return nil }
        let names = ListFormatter.localizedString(byJoining: Array(Set(waiting)).sorted())
        let verb = waiting.count == 1 ? "gets" : "get"
        return "\(names), already in your Inbox with this card, \(verb) \(account.name) too."
    }

    private func save(accountId: String?) async {
        working = true
        defer { working = false }
        if let failure = await shell.purchaseInbox.saveCard(
            original: request.original?.card, name: name, accountId: accountId)
        {
            problem = failure
        } else {
            close()
        }
    }
}
