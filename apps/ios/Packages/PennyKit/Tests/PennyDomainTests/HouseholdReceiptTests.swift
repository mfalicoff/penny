import Foundation
import PennyContracts
import PennyDomain
import Testing

/// The household and trip receipt (MAZ-296) against contracts/fixtures/receipt.json, generated from
/// the web's `householdReceipt` and `receiptCsv` (apps/web/src/domain/receipt.ts).
@Suite("Household receipt")
struct HouseholdReceiptTests {
    typealias Fixture = ReceiptFixture

    static func input(_ wire: Fixture.Input) -> HouseholdReceipt.Input {
        HouseholdReceipt.Input(
            currency: wire.currency,
            members: wire.members.map { HouseholdReceipt.Member(userId: $0.userId, name: $0.name) },
            expenses: wire.expenses.map {
                HouseholdReceipt.Expense(
                    id: $0.id, date: $0.date, title: $0.title, totalCents: $0.totalCents, payerUserId: $0.payerUserId,
                    splits: $0.splits.map { SharedShare(userId: $0.userId, amountCents: $0.amountCents) },
                    category: $0.category.name, deleted: $0.deletedAt != nil, originalAmount: $0.originalAmount,
                    originalCurrency: $0.originalCurrency, rate: $0.rate)
            },
            reimbursements: wire.reimbursements.map {
                HouseholdReceipt.Transfer(
                    fromUserId: $0.fromUserId, toUserId: $0.toUserId, amountCents: $0.amountCents, month: $0.month)
            },
            month: wire.month)
    }

    /// The Swift result in the fixture's shape (as JSON, decoded into the fixture's model), so the
    /// whole receipt is compared at once.
    static func wire(_ receipt: HouseholdReceipt) throws -> Fixture.Receipt {
        let share = { (share: SharedShare) -> [String: Any] in
            ["userId": share.userId, "amountCents": share.amountCents]
        }
        var object: [String: Any] = [
            "currency": receipt.currency,
            "lines": receipt.lines.map { line -> [String: Any] in
                var item: [String: Any] = [
                    "expenseId": line.expenseId, "date": line.date, "title": line.title,
                    "amountCents": line.amountCents, "payerUserId": line.payerUserId, "evenSplit": line.evenSplit,
                ]
                if let original = line.original {
                    item["original"] = ["amount": original.amount, "currency": original.currency]
                }
                return item
            },
            "totalCents": receipt.totalCents,
            "shares": receipt.shares.map(share),
            "settle": receipt.settle.map {
                ["fromUserId": $0.fromUserId, "toUserId": $0.toUserId, "amountCents": $0.amountCents]
            },
            "categories": receipt.categories.map {
                ["name": $0.name, "amountCents": $0.amountCents, "percent": $0.percent] as [String: Any]
            },
            "people": receipt.people.map {
                [
                    "userId": $0.userId, "paidCents": $0.paidCents, "shareCents": $0.shareCents,
                    "netCents": $0.netCents,
                ] as [String: Any]
            },
        ]
        if let month = receipt.month { object["month"] = month }
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(Fixture.Receipt.self, from: data)
    }

    @Test("whenEveryFixtureCase_Receipt_ShouldMatchTheReferenceRule")
    func fixtures() throws {
        let fixture = try Fixtures.decode(Fixture.self, from: "receipt.json")
        #expect(fixture.cases.count >= 6)
        for item in fixture.cases {
            let receipt = try HouseholdReceipt(Self.input(item.input))
            #expect(try Self.wire(receipt) == item.expected, "\(item.name)")
        }
    }

    @Test("whenEveryFixtureCase_ReceiptCsv_ShouldMatchByteForByte")
    func csv() throws {
        let fixture = try Fixtures.decode(Fixture.self, from: "receipt.json")
        for item in fixture.cases {
            let csv = try HouseholdReceipt.csv(Self.input(item.input))
            #expect(Array(csv.utf8) == Array(item.csv.utf8), "\(item.name)")
        }
    }

    @Test("whenTheMonthIsInvalid_Receipt_ShouldBeRefused")
    func invalidMonth() {
        #expect(throws: HouseholdReceipt.Failure.month) {
            try HouseholdReceipt(
                .init(currency: "CAD", members: [], expenses: [], reimbursements: [], month: "2026-13"))
        }
    }

    @Test("whenSharesDoNotAddUp_Receipt_ShouldBeRefused")
    func doesNotAddUp() {
        let expense = HouseholdReceipt.Expense(
            id: "e1", date: "2026-11-01", title: "Rent", totalCents: 100, payerUserId: "a",
            splits: [SharedShare(userId: "a", amountCents: 40)], category: "Home")
        #expect(throws: HouseholdReceipt.Failure.doesNotAddUp) {
            try HouseholdReceipt(.init(currency: "CAD", members: [], expenses: [expense], reimbursements: []))
        }
    }

    @Test("whenFormattingAmountsAndCells_Receipt_ShouldUseTheCurrencysDecimalsAndKeepTextAsText")
    func text() {
        #expect(HouseholdReceipt.amount(392_615, currency: "CAD") == "3926.15")
        #expect(HouseholdReceipt.amount(5, currency: "CAD") == "0.05")
        #expect(HouseholdReceipt.amount(13_700, currency: "JPY") == "13700")
        #expect(HouseholdReceipt.amount(1234, currency: "KWD") == "1.234")
        #expect(HouseholdReceipt.amount(-75_505, currency: "CAD") == "-755.05")
        #expect(HouseholdReceipt.csvCell("=1+1") == "'=1+1")
        #expect(HouseholdReceipt.csvCell("a,\"b\"") == "\"a,\"\"b\"\"\"")
        #expect(HouseholdReceipt.name([], "gone") == "Former member")
    }
}
