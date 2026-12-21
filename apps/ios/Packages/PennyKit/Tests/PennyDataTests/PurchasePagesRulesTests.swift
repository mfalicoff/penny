import Foundation
import PennyDomain
import Testing

@testable import PennyData

/// The purchase sheet's Split and "Receipt, repeat, trip" pages (MAZ-291 phase 3): a purchase as
/// the entry form's draft, Just me's head count, and shares typed as paid. Made-up merchants only.
@Suite("Purchase pages rules")
@MainActor
struct PurchasePagesRulesTests {
    static let metro = PurchaseInboxTests.purchase(merchant: "Metro", amount: 5418, currency: "CAD", card: "Visa")
    static let tap = PurchaseInboxTests.purchase(merchant: "TAP", amount: 28237, currency: "EUR", card: "Visa")
    static let rate = RateChoice(rate: "1.4612", status: .published, date: .day("2026-11-06"))

    @Test("whenJustMeSplitsThreeWays_Draft_ShouldSaveOnlyYourShare")
    func splitThreeWays() throws {
        let draft = PurchaseInboxRules.draft(
            Self.metro, categoryId: "food", accountId: "visa", date: .day("2026-11-08"), home: "CAD", rate: nil,
            extras: .init(split: .equal, shareInput: "3", tripId: "montreal", note: "Weekly groceries"))
        let (entry, rule) = try draft.build(categories: Offline.ledger().categories, home: .cad, makeID: { "e" })
        #expect(entry.total == 5418)
        #expect(entry.share == 1806)
        #expect(entry.participants == 3)
        #expect(entry.tripId == "montreal")
        #expect(entry.note == "Weekly groceries")
        #expect(entry.title == "Metro")
        #expect(rule == nil)
        #expect(try PurchaseInboxRules.personalShare(Self.metro, split: .equal, input: "3") == 1806)
        #expect(try PurchaseInboxRules.personalShare(Self.metro, split: .full, input: "") == 5418)
        #expect(throws: LedgerRuleError.self) {
            try PurchaseInboxRules.personalShare(Self.metro, split: .amount, input: "60")
        }
    }

    @Test("whenAPurchaseRepeatsWeekly_Draft_ShouldStartTheScheduleOnTheNextWeek")
    func repeatsWeekly() throws {
        let draft = PurchaseInboxRules.draft(
            Self.metro, categoryId: "food", accountId: nil, date: .day("2026-11-08"), home: "CAD", rate: nil,
            extras: .init(frequency: .weekly))
        var ids = ["e", "r"].makeIterator()
        let (entry, rule) = try draft.build(
            categories: Offline.ledger().categories, home: .cad, makeID: { ids.next() ?? "x" })
        #expect(rule?.frequency == .weekly)
        #expect(rule?.nextDate == .day("2026-11-15"))
        #expect(entry.recurringId == "r")
    }

    @Test("whenAPurchaseIsInAnotherCurrency_Draft_ShouldConvertAndRepeatInThatCurrency")
    func foreign() throws {
        let draft = PurchaseInboxRules.draft(
            Self.tap, categoryId: "food", accountId: nil, date: .day("2026-11-02"), home: "CAD", rate: Self.rate,
            extras: .init(frequency: .monthly))
        #expect(draft.frequency == .monthly)
        #expect(draft.currency == "EUR")
        let (entry, rule) = try draft.build(categories: Offline.ledger().categories, home: .cad, makeID: { "e" })
        #expect(rule?.originalCurrency == "EUR")
        #expect(rule?.originalAmount == 28237)
        #expect(entry.total == 41260)
        #expect(entry.originalAmount == 28237)
        #expect(entry.originalCurrency == "EUR")
        let same = try PurchaseInboxRules.entry(
            Self.tap, id: "e", categoryId: "food", accountId: nil, date: .day("2026-11-02"), home: "CAD",
            rate: Self.rate)
        #expect(same.total == entry.total)
    }

    @Test("whenSharesAreTypedAsPaid_HouseholdShares_ShouldAddUpToTheHouseholdTotal")
    func householdShares() {
        let paid: [String: Int64] = ["me": 2000, "jo": 1140, "mira": 1139, "sam": 1139]
        let converted = PurchaseInboxRules.householdShares(paid, paidTotal: 5418, householdTotal: 3708)
        #expect(converted.values.reduce(0, +) == 3708)
        #expect(converted["me"] == 1369)
        #expect(converted["jo"] == 780)
        #expect(PurchaseInboxRules.householdShares(paid, paidTotal: 5418, householdTotal: 5418) == paid)
        let even = PurchaseInboxRules.householdShares(["a": 1, "b": 1, "c": 1], paidTotal: 3, householdTotal: 2)
        #expect(even.values.reduce(0, +) == 2)
        #expect(even == ["a": 1, "b": 1, "c": 0])
    }
}
