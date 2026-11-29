import Foundation
import PennyData
import PennyDesign
import PennyDomain
import Testing

@testable import PennyUI

/// The words of the purchase pages and the Done list (MAZ-291 phase 3: `iphone-capture-added`,
/// `iphone-capture-repeat`). Made-up merchants and fixture ids only.
@Suite("Purchase pages text")
struct PurchasePagesTextTests {
    static func item(outcome: String?, householdId: String? = nil, entryId: String? = "e-1") -> WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: "p", merchant: "Metro", amount: 5418, currency: "CAD", card: "Visa", capturedAt: 0, createdAt: 0,
            status: "done", outcome: outcome, entryId: entryId, householdId: householdId)
    }

    static func household(_ name: String, currency: String, trip: Bool) -> WireHousehold {
        WireHousehold(
            id: "h", name: name, currency: currency, creatorId: "me", createdAt: 0, memberCount: trip ? 4 : 2,
            trip: trip ? WireHouseholdTrip(startDate: "2026-11-12", endDate: "2026-11-19") : nil)
    }

    static func expense(total: Int64, mine: Int64) -> WireSharedExpense {
        WireSharedExpense(
            id: "e-1", householdId: "h", title: "TAP", totalCents: total, date: "2026-11-02", payerUserId: "me",
            splitMode: "equal",
            splits: [WireSplit(userId: "me", amountCents: mine), WireSplit(userId: "jo", amountCents: total - mine)],
            category: .other, createdBy: "me", createdAt: 0, updatedBy: "me", updatedAt: 0)
    }

    @Test("whenAPurchaseWentToAHousehold_Destination_ShouldSayWhereWithYourShare")
    func household() {
        let apartment = PurchaseDestination.of(
            Self.item(outcome: "added", householdId: "h"), entry: nil,
            household: Self.household("Apartment", currency: "CAD", trip: false),
            expense: Self.expense(total: 5418, mine: 2709), viewerId: "me", home: "CAD", homeAmount: 5418,
            emailedReceipt: false)
        #expect(apartment.title == "Added to Apartment")
        #expect(apartment.yours == 2709)
        #expect(apartment.symbol == "person.2")
        // Lisbon settles in euros: €282.37 is $412.60 at home, and a quarter of it is yours.
        let lisbon = PurchaseDestination.of(
            Self.item(outcome: "added", householdId: "h"), entry: nil,
            household: Self.household("Lisbon", currency: "EUR", trip: true),
            expense: Self.expense(total: 28237, mine: 7059), viewerId: "me", home: "CAD", homeAmount: 41260,
            emailedReceipt: false)
        #expect(lisbon.title == "Added to Lisbon")
        #expect(lisbon.yours == 10315)
        #expect(lisbon.symbol == "airplane")
    }

    @Test("whenAPurchaseWasAddedAttachedOrDiscarded_Destination_ShouldSaySo")
    func personal() {
        func of(_ outcome: String, entry: LedgerEntry? = nil, emailed: Bool = false) -> String {
            PurchaseDestination.of(
                Self.item(outcome: outcome), entry: entry, household: nil, expense: nil, viewerId: nil, home: "CAD",
                homeAmount: 5418, emailedReceipt: emailed
            ).title
        }
        var withReceipt = LedgerEntry(
            id: "e-1", title: "Mill St. Coffee", kind: .expense, total: 675, share: 675, categoryId: "food",
            date: (CalendarDate("2026-11-09") ?? .earliest))
        #expect(of("added") == "Added to your spending")
        #expect(of("discarded") == "Discarded")
        #expect(of("attached", entry: withReceipt) == "Attached to Mill St. Coffee")
        withReceipt.receipt = ReceiptReference(id: "r", name: "receipt.pdf", uri: "receipts/r", mime: "application/pdf")
        #expect(of("added", entry: withReceipt, emailed: true) == "Added with its emailed receipt")
        #expect(of("added", entry: withReceipt) == "Added with its receipt")
    }

    @Test("whenAPurchaseRepeats_DetailsText_ShouldSayWhenPennyAddsIt")
    func repeats() {
        let sunday = (CalendarDate("2026-11-08") ?? .earliest)
        let next = Recurrence.next(after: sunday, frequency: .weekly, anchorDay: sunday.day)
        #expect(next == (CalendarDate("2026-11-15") ?? .earliest))
        let sentence = PurchaseDetailsText.sentence(
            title: "Metro", amount: "$54.18", frequency: .weekly, date: sunday, next: next)
        #expect(sentence == "Penny adds Metro, $54.18, each Sunday from Nov 15. Pause or change it in Recurring.")
        #expect(PurchaseDetailsText.every(.weekly, date: sunday) == "Sunday")
        #expect(
            PurchaseDetailsText.tripDetail(
                Trip(
                    id: "m", name: "Montréal weekend", startDate: (CalendarDate("2026-12-04") ?? .earliest),
                    endDate: (CalendarDate("2026-12-06") ?? .earliest)))
                == "Dec 4–6 · just you")
    }

    @Test("whenSharesDontAddUp_SplitText_ShouldSayWhatsLeft")
    func left() {
        let item = Self.item(outcome: nil)
        // Amounts as MoneyFormat writes them in this locale ("$4.18" in Canada, "CA$4.18" elsewhere).
        let left = MoneyFormat.amount(418, currency: "CAD")
        let over = MoneyFormat.amount(100, currency: "CAD")
        #expect(PurchaseSplitText.left(.exactRemaining(418), item: item) == "\(left) left to assign")
        #expect(PurchaseSplitText.left(.exactRemaining(-100), item: item) == "\(over) too much")
        #expect(PurchaseSplitText.left(.percentRemaining(2000), item: item) == "20% left to assign")
        #expect(PurchaseSplitText.left(.title, item: item) == nil)
    }
}
