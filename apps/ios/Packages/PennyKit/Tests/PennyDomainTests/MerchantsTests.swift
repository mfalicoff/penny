import Foundation
import PennyContracts
import PennyDomain
import Testing

/// Merchants for Ask Penny (MAZ-298) against contracts/fixtures/merchants.json, generated from the
/// reference rule (apps/web/src/domain/merchants.ts).
struct MerchantsTests {
    struct Fixture: Codable {
        struct Entry: Codable {
            let id: String
            let title: String
            let kind: String
            let share: Int64
            let date: String
        }
        struct Total: Codable, Equatable {
            let key: String
            let name: String
            let amountCents: Int64
            let count: Int
        }
        struct Range: Codable {
            let name: String
            let from: String?
            let to: String?
            let expected: [Total]
        }
        struct Match: Codable {
            let title: String
            let merchant: String
            let matches: Bool
        }
        let generator: String
        let description: String
        let entries: [Entry]
        let totals: [Range]
        let matches: [Match]
    }

    static func rows(_ fixture: Fixture) throws -> [ReportEntry] {
        try fixture.entries.map { entry in
            let date = try #require(CalendarDate(entry.date))
            let kind = try #require(EntryKind(rawValue: entry.kind))
            return ReportEntry.recorded(
                LedgerEntry(
                    id: entry.id, title: entry.title, kind: kind, total: entry.share, share: entry.share,
                    categoryId: "c", date: date))
        }
    }

    @Test("whenEveryFixtureRange_MerchantTotals_ShouldMatchTheReferenceRule")
    func totals() throws {
        let fixture = try Fixtures.decode(Fixture.self, from: "merchants.json")
        let rows = try Self.rows(fixture)
        #expect(fixture.totals.count >= 5)
        for range in fixture.totals {
            let totals = Merchants.totals(
                rows, from: range.from.flatMap(CalendarDate.init), to: range.to.flatMap(CalendarDate.init))
            let wire = totals.map { Fixture.Total(key: $0.key, name: $0.name, amountCents: $0.amount, count: $0.count) }
            #expect(wire == range.expected, "\(range.name)")
        }
    }

    @Test("whenEveryFixturePair_MerchantMatch_ShouldMatchTheReferenceRule")
    func matches() throws {
        let fixture = try Fixtures.decode(Fixture.self, from: "merchants.json")
        for item in fixture.matches {
            #expect(
                Merchants.matches(item.title, merchant: item.merchant) == item.matches,
                "\(item.title) / \(item.merchant)")
        }
    }

    @Test("whenAnAnswerOpensAMerchant_ActivityFilters_ShouldListOnlyItsExpenses")
    func filters() throws {
        let fixture = try Fixtures.decode(Fixture.self, from: "merchants.json")
        let rows = try Self.rows(fixture)
        let filters = ActivityFilters(period: .allTime, kind: .expense, merchant: "Metro")
        let titles = rows.filter { filters.admits($0) }.map(\.title)
        #expect(titles == ["Metro", "metro", "  METRO  ", "Metro Plus"])
        #expect(filters.isNarrowed && filters.hasAnswerScope)
        var cleared = filters
        cleared.clearNarrowing()
        #expect(!cleared.hasAnswerScope && cleared.kind == nil)
    }
}
