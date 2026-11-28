import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Add all (`iphone-capture-add-all`, MAZ-291): every purchase that matches nothing is added with
/// its suggested category and its card's account. A purchase that matches a receipt or an entry,
/// one still on this device, or one in another currency without a rate stays in the Inbox.
struct AddAllSheet: View {
    @Environment(ShellModel.self) private var shell
    let facts: [PurchaseFacts]
    let home: String
    /// Called when the sheet closes, with the first failure.
    let done: (String?) -> Void
    @State private var working = false

    /// Why a purchase stays, or nil when it is added.
    static func stays(_ facts: PurchaseFacts) -> String? {
        if facts.receiptMatch { return "Matches a receipt: review it first" }
        if !facts.matches.isEmpty { return "Matches an entry: review it first" }
        if facts.homeAmount == nil { return "No exchange rate yet: review it first" }
        if facts.suggestion == nil { return "No category yet: review it first" }
        return nil
    }

    var body: some View {
        let plan = PurchaseInboxRules.addAllPlan(facts) { Self.stays($0) != nil }
        let total = plan.add.compactMap(\.homeAmount).reduce(0, +)
        NavigationStack {
            List {
                Section {
                    Text(
                        "Each purchase is added as an expense with its suggested category and its card's account. You can still edit them in Activity."
                    )
                    .font(.body)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                }
                if !plan.add.isEmpty {
                    CardSection(plan.add.count == 1 ? "1 purchase" : "\(plan.add.count) purchases") {
                        ForEach(plan.add) { fact in row(fact, line: line(fact)) }
                    } footer: {
                        // Right under the list, as on the card.
                        HStack {
                            Text("Total")
                            Spacer()
                            Text(MoneyFormat.amount(total, currency: home)).font(.body.weight(.bold).monospacedDigit())
                                .foregroundStyle(PennyColor.label)
                        }
                        .font(.body)
                        .foregroundStyle(PennyColor.secondaryLabel)
                        .textCase(nil)
                        .padding(.top, 6)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("addAll.total")
                    }
                }
                if !plan.stay.isEmpty {
                    CardSection("Stays in the Inbox") {
                        ForEach(plan.stay) { fact in row(fact, line: Self.stays(fact) ?? "") }
                    } footer: {
                        Text("Emailed receipts aren't expenses, so Add all leaves them for you to attach.")
                    }
                }
                Section {
                    PennyButton(PurchaseInboxRules.addCountLabel(plan.add.count), systemImage: "checkmark") {
                        Task {
                            working = true
                            let result = await shell.addAllPurchases(plan.add)
                            working = false
                            done(result.failure)
                        }
                    }
                    .disabled(working || plan.add.isEmpty || !shell.purchaseInbox.isAvailable)
                    .accessibilityIdentifier("addAll.add")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            .insetGroupedList()
            .background(PennyColor.background)
            .navigationTitle("Add all")
            .toolbarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { done(nil) }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("addAll.close")
                }
            }
            .pennySolidBars()
        }
        .presentationDetents([.large])
        .accessibilityIdentifier("screen.addAll")
    }

    /// "Transport · No account · Today".
    private func line(_ fact: PurchaseFacts) -> String {
        [
            fact.suggestion?.category.name, fact.account?.name ?? "No account",
            PurchaseText.shortWhen(fact.item.capturedAt, now: shell.now()),
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    private func row(_ fact: PurchaseFacts, line: String) -> some View {
        let category = fact.suggestion?.category
        return HStack(spacing: 12) {
            CategoryIcon(
                symbol: EntryText.tileSymbol(.expense, category: category),
                color: EntryText.tileColor(.expense, category: category, id: category?.id ?? ""))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: fact.item.merchant).font(.headline).lineLimit(1)
                Text(verbatim: line).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 1) {
                if let amount = fact.homeAmount {
                    MoneyText(amount, meaning: .expense, currency: home, style: .headline)
                }
                if fact.item.currency != home {
                    Text(PurchaseText.paid(fact.item, home: home)).font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(PennyColor.secondaryLabel)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("addAll.purchase.\(fact.item.id)")
    }
}
