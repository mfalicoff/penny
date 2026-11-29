import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Where a triaged purchase went (`iphone-capture-added`, `web-capture-added`): "Added to
/// Apartment · yours $27.09", "Added to your spending", "Added with its emailed receipt",
/// "Added to Lisbon · yours $103.15", "Discarded".
struct PurchaseDestination: Equatable {
    enum Kind: Equatable {
        case household(name: String, isTrip: Bool)
        case personal
        case emailedReceipt
        case receipt
        case attached(title: String?)
        case discarded
        case done
    }

    var kind: Kind
    /// Your share, in your home currency, for a household or a trip.
    var yours: Int64?

    var symbol: String {
        switch kind {
        case .household(_, let isTrip): isTrip ? "airplane" : "person.2"
        case .personal: "person.badge.plus"
        case .emailedReceipt, .receipt, .attached: "link"
        case .discarded: "trash"
        case .done: "checkmark"
        }
    }

    var title: String {
        switch kind {
        case .household(let name, _): "Added to \(name)"
        case .personal: "Added to your spending"
        case .emailedReceipt: "Added with its emailed receipt"
        case .receipt: "Added with its receipt"
        case .attached(let title?): "Attached to \(title)"
        case .attached(nil): "Attached to an entry"
        case .discarded: "Discarded"
        case .done: "Done"
        }
    }

    /// Where `item` went, from what this device knows: the ledger's entry, the household's name
    /// and, when `expense` is known, your share of it in `home` (the household's currency scaled
    /// to the purchase's home amount, so a trip in euros shows what counts in your spending).
    static func of(
        _ item: WirePurchaseInboxItem, entry: LedgerEntry?, household: WireHousehold?, expense: WireSharedExpense?,
        viewerId: String?, home: String, homeAmount: Int64?, emailedReceipt: Bool
    ) -> PurchaseDestination {
        switch item.outcome {
        case "discarded": return PurchaseDestination(kind: .discarded)
        case "attached": return PurchaseDestination(kind: .attached(title: entry?.title))
        case "added":
            if item.householdId != nil {
                let name = household?.name ?? "a shared expense"
                var yours: Int64?
                if let expense, let viewerId, let homeAmount, expense.totalCents > 0 {
                    let share = expense.splits.first { $0.userId == viewerId }?.amountCents ?? 0
                    if household?.currency ?? home == home {
                        yours = share
                    } else {
                        let (quotient, remainder) = expense.totalCents.dividingFullWidth(
                            share.multipliedFullWidth(by: homeAmount))
                        yours = quotient + (remainder * 2 >= expense.totalCents ? 1 : 0)
                    }
                }
                return PurchaseDestination(
                    kind: .household(name: name, isTrip: household?.trip != nil), yours: yours)
            }
            if entry?.receipt != nil { return PurchaseDestination(kind: emailedReceipt ? .emailedReceipt : .receipt) }
            return PurchaseDestination(kind: .personal)
        default: return PurchaseDestination(kind: .done)
        }
    }
}

/// One purchase in Done: its entry's category, the merchant, the amount (struck through when
/// discarded), the category, card and when, and where it went.
struct PurchaseDoneRow: View {
    @Environment(ShellModel.self) private var shell
    let facts: PurchaseFacts
    let ledger: Ledger
    @State private var expense: WireSharedExpense?

    private var item: WirePurchaseInboxItem { facts.item }
    private var home: String { ledger.currency.rawValue }
    private var entry: LedgerEntry? { item.entryId.flatMap { ledger.entry(id: $0) } }
    private var household: WireHousehold? {
        item.householdId.flatMap { id in shell.households.households.first { $0.id == id } }
    }
    private var discarded: Bool { item.outcome == "discarded" }
    /// What it cost at home: the added entry's own total once there is one (saved at the day's rate).
    private var homeAmount: Int64? {
        if let entry, item.householdId == nil { return entry.total }
        return facts.homeAmount
    }

    private var destination: PurchaseDestination {
        let receiptId = entry?.receipt?.id
        return PurchaseDestination.of(
            item, entry: entry, household: household, expense: expense,
            viewerId: item.householdId.flatMap { shell.households.model(for: $0)?.people.meId }
                ?? shell.households.meId,
            home: home, homeAmount: homeAmount,
            emailedReceipt: receiptId.map { shell.receiptInbox.isInboxReceipt($0) } ?? false)
    }

    var body: some View {
        let category =
            discarded ? nil : (entry.flatMap { ledger.category(id: $0.categoryId) } ?? facts.suggestion?.category)
        HStack(alignment: .top, spacing: 12) {
            if discarded {
                CategoryIcon.neutral(symbol: "trash")
            } else {
                CategoryIcon(
                    symbol: EntryText.tileSymbol(.expense, category: category),
                    color: EntryText.tileColor(.expense, category: category, id: category?.id ?? ""))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: item.merchant).font(.headline).foregroundStyle(PennyColor.label).lineLimit(1)
                    Spacer(minLength: 8)
                    amount
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: meta(category: category)).font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    Spacer(minLength: 8)
                    if item.currency != home, homeAmount != nil, !discarded {
                        Text(PurchaseText.paid(item, home: home)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                let destination = destination
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: destination.symbol).font(.footnote).accessibilityHidden(true)
                    Text(
                        "\(Text(destination.title).fontWeight(discarded ? .regular : .semibold))\(Text(destination.yours.map { " · yours \(MoneyFormat.amount($0, currency: home))" } ?? "").foregroundStyle(PennyColor.secondaryLabel))"
                    )
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
                .foregroundStyle(discarded ? PennyColor.secondaryLabel : PennyColor.label)
                .padding(.top, 2)
                .accessibilityIdentifier("purchaseDone.destination")
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .task(id: item.entryId) { await loadExpense() }
    }

    @ViewBuilder private var amount: some View {
        if discarded {
            Text(homeAmount.map { "–" + MoneyFormat.amount($0, currency: home) } ?? PurchaseText.paid(item, home: home))
                .font(.headline.monospacedDigit())
                .strikethrough()
                .foregroundStyle(PennyColor.tertiaryLabel)
        } else if let homeAmount {
            MoneyText(homeAmount, meaning: .expense, currency: home, style: .headline)
        } else {
            Text(PurchaseText.paid(item, home: home)).font(.headline.monospacedDigit())
        }
    }

    private func meta(category: LedgerCategory?) -> String {
        let account = entry?.accountId.flatMap { ledger.account(id: $0)?.name } ?? facts.account?.name ?? item.card
        return [category?.name, account, PurchaseText.listWhen(item.capturedAt, now: shell.now())]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// Your share of a shared expense: the household's month may not be loaded.
    private func loadExpense() async {
        // Household names for "Added to Maison": the Shared tab may not have read them yet.
        if item.householdId != nil, shell.households.isAvailable, shell.households.load == .idle {
            await shell.households.refresh()
        }
        guard let householdId = item.householdId, let entryId = item.entryId,
            let model = shell.households.model(for: householdId)
        else { return }
        if let known = model.expense(entryId) {
            expense = known
            return
        }
        if model.detail == nil { await model.refresh() }
        if case .success(let loaded) = await model.loadExpense(entryId) { expense = loaded }
    }
}
