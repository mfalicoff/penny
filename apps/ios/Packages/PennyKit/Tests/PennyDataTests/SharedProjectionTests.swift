import Foundation
import PennyData
import PennyDomain
import Synchronization
import Testing

/// Answers queued per period (`2026-11`, `2026`, `all`); a period with none queued is unreachable.
final class QueuedProjection: SharedProjectionService {
    private let answers: Mutex<[String: [Result<WireHouseholdProjection, APIError>]]>
    private let calls = Mutex<[String]>([])

    init(_ answers: [String: [Result<WireHouseholdProjection, APIError>]]) {
        self.answers = Mutex(answers)
    }

    var asked: [String] { calls.withLock { $0 } }

    static func key(_ period: ActivityFilters.Period) -> String {
        switch period {
        case .month(let month): "\(month)"
        case .year(let year): String(year)
        case .allTime: "all"
        }
    }

    func projection(period: ActivityFilters.Period) async throws -> WireHouseholdProjection {
        let key = Self.key(period)
        calls.withLock { $0.append(key) }
        let next = answers.withLock { queue -> Result<WireHouseholdProjection, APIError> in
            guard var list = queue[key], !list.isEmpty else { return .failure(.unreachable) }
            let first = list.removeFirst()
            queue[key] = list
            return first
        }
        return try next.get()
    }
}

@Suite("Household projection for Home")
@MainActor
struct SharedProjectionTests {
    static let november = MonthKey(year: 2026, month: 11) ?? MonthKey(.earliest)
    static let october = MonthKey(year: 2026, month: 10) ?? MonthKey(.earliest)

    /// One projected row as both servers send it. Fixture values only.
    static func row(
        _ id: String, date: String, total: Int64, share: Int64, scheduled: Bool? = nil, recurringId: String? = nil,
        currency: String? = "CAD", payer: String? = nil
    ) -> String {
        var fields = [
            #""id":"\#(id)""#, #""householdId":"maison""#, #""title":"Groceries""#, #""date":"\#(date)""#,
            #""totalCents":\#(total)"#, #""shareCents":\#(share)"#, #""payerUserId":"user-a""#,
            ##""category":{"name":"Groceries","icon":"basket-outline","color":"#0FA3A3"}"##, #""note":"""#,
        ]
        if let currency { fields.append(#""householdCurrency":"\#(currency)""#) }
        if let scheduled { fields.append(#""scheduled":\#(scheduled)"#) }
        if let recurringId { fields.append(#""recurringId":"\#(recurringId)""#) }
        if let payer { fields.append(payer) }
        return "{" + fields.joined(separator: ",") + "}"
    }

    static func answer(recorded: [String] = [], scheduled: [String] = []) throws -> WireHouseholdProjection {
        let json =
            #"{"transactions":[\#(recorded.joined(separator: ","))],"scheduled":[\#(scheduled.joined(separator: ","))]}"#
        return try JSONDecoder().decode(WireHouseholdProjection.self, from: Data(json.utf8))
    }

    @Test("whenAskedForAMonth_HouseholdProjection_ShouldSendAnAuthenticatedGETWithTheMonth")
    func request() async throws {
        let transport = StubTransport(json: #"{"transactions":[],"scheduled":[]}"#)
        let projection = try await APIFixtures.client(transport: transport).householdProjection(month: Self.november)
        #expect(projection == WireHouseholdProjection())
        let sent = try #require(transport.sent.first)
        #expect(sent.httpMethod == "GET")
        #expect(sent.url?.path == "/api/households/projection")
        #expect(sent.url?.query == "month=2026-11")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer \(APIFixtures.token)")
    }

    @Test("whenTheServerAnswers_SharedProjectionModel_ShouldGiveSharesForTheReportOnce")
    func loads() async throws {
        let shared = Self.row("e1", date: "2026-11-03", total: 9000, share: 3000)
        let preview = Self.row(
            "rent:2026-11-20", date: "2026-11-20", total: 200_000, share: 100_000, scheduled: true,
            recurringId: "rent")
        let service = QueuedProjection([
            "2026-10": [.success(try Self.answer(recorded: [shared]))],
            "2026-11": [.success(try Self.answer(recorded: [shared], scheduled: [preview]))],
        ])
        let model = SharedProjectionModel(service: service)
        #expect(model.isAvailable)
        await model.refresh(Self.november)
        await model.refresh(Self.october)
        #expect(model.status(for: Self.november) == .loaded)
        let rows = model.shares(currency: .cad)
        #expect(rows.recorded.count == 2, "the same row from two months' answers; the report keeps one")
        #expect(rows.scheduled.map(\.id) == ["rent:2026-11-20"])
        #expect(rows.scheduled.allSatisfy { $0.scheduled })
        let report = LedgerReport(ledger: Ledger(), shared: rows.recorded, sharedScheduled: rows.scheduled)
        let summary = report.month(Self.november)
        #expect(summary.recorded.expense == 3000, "the viewer's share, once")
        #expect(summary.projected.expense == 103_000)
    }

    @Test(
        "whenTheServerSaysWhoPaid_SharedProjectionModel_ShouldNameThePayerOnTheShare",
        arguments: [
            (#""paidByYou":true,"payer":{"email":"alex@example.test"}"#, SharedPayer.you),
            (#""paidByYou":false,"payer":{"email":"bea@example.test","displayName":"Béa"}"#, .member(name: "Béa")),
            (
                #""paidByYou":false,"payer":{"email":"bea@example.test","displayName":"  "}"#,
                .member(name: "bea@example.test")
            ),
            (
                #""paidByYou":false,"payer":{"email":"deleted-1@example.test","deleted":true}"#,
                .member(name: "Former member")
            ),
            // A server from before MAZ-275 sends no payer.
            (nil, nil),
        ] as [(String?, SharedPayer?)])
    func payer(fields: String?, expected: SharedPayer?) async throws {
        let shared = Self.row("e1", date: "2026-11-03", total: 9000, share: 3000, payer: fields)
        let service = QueuedProjection(["2026-11": [.success(try Self.answer(recorded: [shared]))]])
        let model = SharedProjectionModel(service: service)
        await model.refresh(Self.november)
        let row = try #require(model.shares(currency: .cad).recorded.first)
        #expect(row.payer == expected)
        #expect(ReportEntry.shared(row).payer == expected)
    }

    @Test("whenARefreshFails_SharedProjectionModel_ShouldKeepTheLastAnswerAndSaySo")
    func failureKeepsRows() async throws {
        let shared = Self.row("e1", date: "2026-11-03", total: 9000, share: 3000)
        let service = QueuedProjection(["2026-11": [.success(try Self.answer(recorded: [shared])), .failure(.offline)]])
        let model = SharedProjectionModel(service: service)
        await model.refresh(Self.november)
        let revision = model.revision
        await model.refresh(Self.november)
        #expect(
            model.status(for: Self.november)
                == .failed("You're offline. Shared expenses update when you're back online."))
        #expect(model.shares(currency: .cad).recorded.count == 1)
        #expect(model.revision == revision, "nothing changed, so a cached report stays valid")
    }

    @Test("whenTheServerHasNoHouseholds_SharedProjectionModel_ShouldShowThePersonalMonth")
    func notFound() async throws {
        let model = SharedProjectionModel(service: QueuedProjection(["2026-11": [.failure(.notFound(message: nil))]]))
        await model.refresh(Self.november)
        #expect(model.status(for: Self.november) == .loaded)
        #expect(model.shares(currency: .cad).recorded.isEmpty)
    }

    @Test("whenARowCantBeRead_SharedProjectionModel_ShouldLeaveItOut")
    func unreadable() async throws {
        let model = SharedProjectionModel(
            service: QueuedProjection([
                "2026-11": [
                    .success(
                        try Self.answer(recorded: [
                            Self.row("bad-date", date: "2026-11-31", total: 100, share: 50),
                            Self.row("other-currency", date: "2026-11-02", total: 100, share: 50, currency: "JPY"),
                            Self.row("unknown-currency", date: "2026-11-02", total: 100, share: 50, currency: "XXX"),
                            Self.row("no-currency", date: "2026-11-02", total: 100, share: 50, currency: nil),
                        ]))
                ]
            ]))
        await model.refresh(Self.november)
        // Any ISO 4217 household currency is read (contract 2.5.0); `LedgerReport` leaves a row in
        // another currency out unless it has home amounts. An unknown code is unreadable.
        #expect(model.shares(currency: .eur).recorded.map(\.id) == ["other-currency", "no-currency"])
        #expect(model.shares(currency: .eur).recorded.last?.currency == "EUR", "a missing currency is the ledger's")
    }

    @Test("whenThereIsNoService_SharedProjectionModel_ShouldStayIdleWithNoRows")
    func demo() async {
        let model = SharedProjectionModel(service: nil)
        #expect(!model.isAvailable)
        await model.refresh(Self.november)
        #expect(model.status(for: Self.november) == .idle)
        #expect(model.shares(currency: .cad).recorded.isEmpty)
    }

    @Test("whenAYearIsRead_SharedProjectionModel_ShouldAskOnceAndCountItsRowsWithTheMonths")
    func year() async throws {
        let march = Self.row("e1", date: "2026-03-03", total: 9000, share: 3000)
        let november = Self.row("e2", date: "2026-11-03", total: 4000, share: 2000)
        let service = QueuedProjection([
            "2026": [.success(try Self.answer(recorded: [march, november]))],
            "2026-11": [.success(try Self.answer(recorded: [november]))],
        ])
        let model = SharedProjectionModel(service: service)
        let before = model.revision
        await model.refresh(year: 2026)
        #expect(service.asked == ["2026"], "one request for the year, not twelve")
        #expect(model.status(forYear: 2026) == .loaded)
        #expect(model.revision > before)
        await model.refresh(Self.november)
        let rows = model.shares(currency: .cad)
        let report = LedgerReport(ledger: Ledger(), shared: rows.recorded, sharedScheduled: rows.scheduled)
        #expect(report.month(Self.november).recorded.expense == 2000, "a row in the year and its month counts once")
        let march2026 = try #require(MonthKey(year: 2026, month: 3))
        #expect(report.month(march2026).recorded.expense == 3000)
    }

    @Test("whenAYearFails_SharedProjectionModel_ShouldKeepItsLastAnswerAndSaySo")
    func yearFails() async throws {
        let row = Self.row("e1", date: "2026-03-03", total: 9000, share: 3000)
        let service = QueuedProjection([
            "2026": [.success(try Self.answer(recorded: [row])), .failure(.offline), .failure(.notFound(message: nil))]
        ])
        let model = SharedProjectionModel(service: service)
        await model.refresh(year: 2026)
        await model.refresh(year: 2026)
        #expect(
            model.status(forYear: 2026) == .failed("You're offline. Shared expenses update when you're back online."))
        #expect(model.shares(currency: .cad).recorded.map { $0.id } == ["e1"])
        await model.refresh(year: 2026)
        #expect(model.status(forYear: 2026) == .loaded)
        #expect(model.shares(currency: .cad).recorded.isEmpty, "no households: nothing shared")
    }
}
