import Foundation
import XCTest
@testable import PennyContracts

/// MAZ-62: every Swift-consumed fixture decodes strictly into typed models and matches
/// its manifest hash. Behavior assertions join as the rules are ported (MAZ-70 onward).
final class FixtureDecodingTests: XCTestCase {
    func testManifestHashesMatchEveryFixture() throws {
        let manifest = try Fixtures.decode(FixtureManifest.self, from: "manifest.json")
        XCTAssertGreaterThan(manifest.fixtures.count, 10)
        for entry in manifest.fixtures {
            XCTAssertEqual(try Fixtures.sha256(entry.file), entry.sha256, entry.file)
            XCTAssertEqual(Set(entry.consumers.keys), ["csharp", "swift", "typescript"], entry.file)
        }
    }

    func testSha256MatchesKnownVectors() {
        XCTAssertEqual(SHA256.hex([]), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(SHA256.hex(Array("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(
            SHA256.hex(Array(String(repeating: "a", count: 1000).utf8)),
            "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3"
        )
    }

    func testGoldenFixturesDecodeStrictly() throws {
        let money = try Fixtures.decode(MoneyFixture.self, from: "money.json")
        XCTAssertTrue(money.parse.allSatisfy { ($0.cents == nil) != ($0.error == nil) })
        XCTAssertEqual(money.parse.compactMap(\.cents).max(), 99_999_999_999)
        let recurrence = try Fixtures.decode(RecurrenceFixture.self, from: "recurrence.json")
        XCTAssertTrue(recurrence.sequences.allSatisfy { $0.dates.first == $0.start && $0.dates.count == 13 })
        let merge = try Fixtures.decode(MergeFixture.self, from: "merge-conflicts.json")
        XCTAssertTrue(merge.cases.allSatisfy { $0.expected.version == 4 })
        // Contract 2.3.0: the dismissal cases carry `dismissedSuggestions`; the older ones omit it.
        XCTAssertTrue(merge.cases.contains { $0.expected.dismissedSuggestions != nil })
        XCTAssertTrue(merge.cases.contains { $0.base.dismissedSuggestions == nil })
        let suggestions = try Fixtures.decode(RecurringSuggestionsFixture.self, from: "recurring-suggestions.json")
        XCTAssertFalse(suggestions.keys.isEmpty)
        XCTAssertTrue(suggestions.cases.contains { $0.expected.isEmpty })
        XCTAssertTrue(suggestions.cases.contains { $0.ledger.dismissedSuggestions != nil })
        for item in suggestions.cases {
            for suggestion in item.expected {
                XCTAssertEqual(suggestion.id, "\(suggestion.kind)|\(suggestion.key)|\(suggestion.frequency)", item.name)
                XCTAssertEqual(suggestion.entryIds.count, suggestion.count, item.name)
                XCTAssertGreaterThan(suggestion.nextDate, item.today, item.name)
            }
        }
        let splits = try Fixtures.decode(SharedSplitsFixture.self, from: "shared-splits.json")
        for item in splits.cases where item.error != true {
            XCTAssertEqual(item.expected?.reduce(0) { $0 + $1.amountCents }, item.totalCents, item.name)
        }
        let parity = try Fixtures.decode(ParityFixture.self, from: "parity-cases.json")
        XCTAssertFalse(parity.dates.isEmpty)
        let totals = try Fixtures.decode(MonthTotalsFixture.self, from: "month-totals.json")
        XCTAssertTrue(totals.cases.allSatisfy { totals.ledgers[$0.ledger] != nil })
        XCTAssertTrue(totals.cases.contains { $0.clock != nil })
        let shared = try Fixtures.decode(SharedCategoriesFixture.self, from: "shared-categories.json")
        XCTAssertEqual(Set(shared.expected.categoryIds.keys), Set(shared.projection.map(\.id)))
        XCTAssertTrue(shared.expected.addedCategories.allSatisfy { $0.kind == "expense" })
        let review = try Fixtures.decode(MonthReviewFixture.self, from: "month-review.json")
        XCTAssertTrue(review.cases.allSatisfy { review.ledgers[$0.ledger] != nil && review.projections[$0.projection] != nil })
        XCTAssertTrue(review.cases.allSatisfy { $0.expected.split.othersPaid == $0.expected.split.total - $0.expected.split.share })
        XCTAssertTrue(review.cases.contains { $0.expected.empty })
        XCTAssertTrue(review.cases.contains { $0.expected.previous.spent == nil })
        XCTAssertTrue(review.cases.contains { $0.expected.biggestChanges.contains { $0.percent == nil } })
        XCTAssertFalse(review.banner.isEmpty)
        let receipt = try Fixtures.decode(ReceiptFixture.self, from: "receipt.json")
        XCTAssertTrue(receipt.cases.allSatisfy { $0.expected.totalCents == $0.expected.lines.reduce(0) { $0 + $1.amountCents } })
        XCTAssertTrue(receipt.cases.contains { $0.expected.lines.isEmpty && $0.expected.settle.isEmpty })
        XCTAssertTrue(receipt.cases.contains { $0.input.month == nil })
        XCTAssertTrue(receipt.cases.allSatisfy { $0.csv.hasPrefix("\u{FEFF}Date,Title,") })
        let year = try Fixtures.decode(YearReviewFixture.self, from: "year-review.json")
        XCTAssertTrue(year.cases.allSatisfy { year.ledgers[$0.ledger] != nil && year.projections[$0.projection] != nil })
        XCTAssertTrue(year.cases.allSatisfy { $0.expected.months.count == 12 })
        XCTAssertTrue(year.cases.allSatisfy { $0.expected.spent == $0.expected.months.reduce(0) { $0 + $1.spent } })
        XCTAssertTrue(year.cases.contains { $0.expected.empty && $0.expected.from == nil })
        XCTAssertTrue(year.cases.contains { $0.expected.shared.payers.contains { $0.payer?.deleted == true } })
        XCTAssertTrue(year.households.contains { $0.trip != nil })
        XCTAssertTrue(year.window.contains { $0.year != nil && $0.banner == nil })
        XCTAssertTrue(year.window.contains { $0.banner != nil })
        // MAZ-151: entries in several currencies.
        let currency = try Fixtures.decode(CurrencyFixture.self, from: "currency.json")
        // Contract 2.7.0: any listed currency is a home currency (before, CAD, USD, EUR or GBP).
        XCTAssertEqual(currency.homeCurrencies, currency.currencies.map(\.code))
        XCTAssertTrue(currency.entryAmounts.contains { $0.home == "JPY" } && currency.entryAmounts.contains { $0.home == "KWD" })
        XCTAssertTrue(currency.ledgers.contains { $0.valid && $0.ledger.currency == "JPY" })
        XCTAssertTrue(currency.ledgers.contains { !$0.valid && $0.ledger.currency == "XXX" })
        XCTAssertEqual(currency.currencies.map(\.code), currency.currencies.map(\.code).sorted())
        XCTAssertTrue(currency.currencies.allSatisfy { [0, 2, 3].contains($0.minorUnits) })
        XCTAssertTrue(Set(currency.homeCurrencies).isSubset(of: currency.currencies.map(\.code)))
        XCTAssertTrue(currency.parse.allSatisfy { ($0.amount == nil) != ($0.error == nil) })
        XCTAssertTrue(currency.rates.allSatisfy { ($0.rate == nil) != ($0.error == nil) })
        XCTAssertTrue(currency.entryAmounts.allSatisfy { ($0.expected == nil) != ($0.error == nil) })
        XCTAssertTrue(currency.ledgers.contains { $0.valid } && currency.ledgers.contains { !$0.valid })
        // Contract 2.6.0: personal trips may carry a currency.
        XCTAssertTrue(currency.ledgers.contains { $0.ledger.trips?.contains { $0.currency != nil } == true })
        // Contract 2.8.0: rules in another currency. Valid ones carry all three foreign fields and no
        // rate status or date; materialize records each entry in that currency, provisional, and only
        // dates the rule is due through today.
        XCTAssertTrue(currency.ledgers.contains { item in
            item.valid && item.ledger.recurring.contains { $0.originalCurrency != nil && $0.participants != nil }
        })
        for item in currency.ledgers where item.valid {
            for rule in item.ledger.recurring {
                XCTAssertEqual(rule.originalAmount == nil, rule.originalCurrency == nil, item.name)
                XCTAssertEqual(rule.originalAmount == nil, rule.rate == nil, item.name)
                XCTAssertNil(rule.rateStatus, item.name)
                XCTAssertNil(rule.rateDate, item.name)
            }
        }
        XCTAssertGreaterThanOrEqual(currency.recurringRules.count, 5)
        for item in currency.recurringRules {
            let before = Set(item.ledger.transactions.map(\.id))
            let recorded = item.expected.transactions.filter { !before.contains($0.id) }
            XCTAssertEqual(Array(item.expected.transactions.prefix(item.ledger.transactions.count)), item.ledger.transactions, item.name)
            for entry in recorded {
                let rule = try XCTUnwrap(item.ledger.recurring.first { $0.id == entry.recurringId }, item.name)
                XCTAssertEqual(entry.id, "\(rule.id):\(entry.date)", item.name)
                XCTAssertLessThanOrEqual(entry.date, item.today, item.name)
                XCTAssertEqual(entry.originalCurrency, rule.originalCurrency, item.name)
                XCTAssertEqual(entry.originalAmount, rule.originalAmount, item.name)
                XCTAssertEqual(entry.rateStatus, "provisional", item.name)
                XCTAssertNotNil(entry.rateDate, item.name)
            }
            XCTAssertTrue(item.expected.recurring.allSatisfy { !$0.active || $0.nextDate > item.today }, item.name)
        }
        XCTAssertTrue(currency.recurringRules.contains { $0.expected.transactions.count == $0.ledger.transactions.count })
        XCTAssertTrue(suggestions.cases.contains { $0.expected.contains { $0.originalCurrency != nil && $0.rate != nil } })
        XCTAssertTrue(merge.cases.contains { item in item.base.recurring.contains { $0.originalCurrency != nil } })
        let sharedCurrency = try Fixtures.decode(SharedCurrencyFixture.self, from: "shared-currency.json")
        XCTAssertTrue(sharedCurrency.memberAmounts.contains { ($0.expected, $0.error) == (nil, nil) })
        XCTAssertTrue(sharedCurrency.settleIn.contains { $0.error != nil })
        XCTAssertTrue(sharedCurrency.projection.rows.contains { $0.home != nil })
        XCTAssertTrue(merge.cases.contains { item in item.local.transactions.contains { $0.originalCurrency != nil } })
    }

    func testScenarioFixturesDecodeStrictlyAndAgree() throws {
        let seeds = try Fixtures.decode(SeedFixture.self, from: "full-stack-seeds.json")
        let states = try Fixtures.decode(RedesignStates.self, from: "redesign-states.json")
        XCTAssertEqual(states.states.count, 323)
        XCTAssertEqual(states.palettes, ["light", "dark"])
        for state in states.states {
            guard let name = state.scenario else {
                XCTAssertNotNil(state.client, state.specimen)
                continue
            }
            let scenario = try XCTUnwrap(seeds.scenarios.first { $0.name == name }, state.specimen)
            XCTAssertTrue(scenario.users.contains(state.as ?? ""), state.specimen)
        }
        let total = try XCTUnwrap(states.totals["alex-2026-10"])
        XCTAssertEqual(total.projected.expenseCents, total.recorded.expenseCents + total.scheduled.reduce(0) { $0 + $1.shareCents })
        // MAZ-136: dana's income after today is expected; projected adds it and the scheduled pay.
        let future = try XCTUnwrap(states.totals["dana-2026-10"])
        XCTAssertFalse(future.expected.isEmpty)
        XCTAssertTrue(future.expected.allSatisfy { $0.date > future.today })
        XCTAssertEqual(
            future.projected.incomeCents,
            future.recorded.incomeCents + (future.expected.map(\.shareCents) + future.scheduled.map(\.shareCents)).reduce(0, +))
        XCTAssertNotNil(seeds.scenarios.first { $0.name == "future-income" })
    }

    func testUnknownMemberIsRejected() throws {
        struct Point: Codable { var x: Int }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data(#"{"x":1,"y":2}"#.utf8).write(to: directory.appendingPathComponent("point.json"))
        setenv("PENNY_CONTRACT_FIXTURES", directory.path, 1)
        defer { unsetenv("PENNY_CONTRACT_FIXTURES") }
        XCTAssertThrowsError(try Fixtures.decode(Point.self, from: "point.json"))
    }
}
