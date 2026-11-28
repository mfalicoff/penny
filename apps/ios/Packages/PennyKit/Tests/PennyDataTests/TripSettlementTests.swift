import Foundation
import PennyData
import PennyDomain
import Testing

/// A shared trip settles as a whole: its balances and suggestions add up across every month of
/// the trip, read from `GET …/trip-settlement` and recorded with `POST …/trip-settlement/
/// reimbursements`, with no month-end cutoff. Households keep settling month by month. Fixture
/// ids and `.test` emails only.
enum TripSettlementFixtures {
    static let tripId = TripFixtures.tripId
    static let beaPays = WireTransfer(fromUserId: FakeHouseholds.bea, toUserId: FakeHouseholds.me, amountCents: 40_000)
    static let camPays = WireTransfer(fromUserId: FakeHouseholds.cam, toUserId: FakeHouseholds.me, amountCents: 2_000)

    /// The Lisbon trip (Alex, Bea, Cam): the whole trip has Alex owed $420.00, while November
    /// alone (the month recap) would say something else.
    static func server() -> FakeHouseholds {
        let fake = FakeHouseholds()
        fake.state.withLock { state in
            state.households = [TripFixtures.sharedTrip(members: 3)]
            state.members[tripId] = [
                FakeHouseholds.member(FakeHouseholds.me), FakeHouseholds.member(FakeHouseholds.bea),
                FakeHouseholds.member(FakeHouseholds.cam),
            ]
            state.tripSettlements[tripId] = WireTripSettlement(
                balances: [
                    WireBalance(userId: FakeHouseholds.me, balanceCents: 42_000),
                    WireBalance(userId: FakeHouseholds.bea, balanceCents: -40_000),
                    WireBalance(userId: FakeHouseholds.cam, balanceCents: -2_000),
                ],
                suggestions: [beaPays, camPays])
            state.recaps["\(tripId) 2026-11"] = WireMonthRecap(
                month: "2026-11",
                balances: [
                    WireBalance(userId: FakeHouseholds.me, balanceCents: 2_000),
                    WireBalance(userId: FakeHouseholds.cam, balanceCents: -2_000),
                ],
                suggestions: [camPays], overdueMonths: ["2026-10"])
        }
        return fake
    }

    @MainActor
    static func directory(_ fake: FakeHouseholds) -> HouseholdDirectory {
        HouseholdDirectory(
            service: fake, email: FakeHouseholds.email, month: { FakeHouseholds.november }, timezoneOffset: { 300 })
    }
}

@Suite("Trip settlement API client")
struct TripSettlementClientTests {
    @Test("whenReadingATripSettlement_APIClient_ShouldUseTheTripRouteAndKeepEveryField")
    func read() async throws {
        let json =
            #"{"reimbursements":[{"id":"r1","householdId":"t 1","month":"2026-10","fromUserId":"b","toUserId":"a","amountCents":1800,"createdBy":"b","createdAt":1}],"balances":[{"userId":"a","balanceCents":4200},{"userId":"b","balanceCents":-4200}],"suggestions":[{"fromUserId":"b","toUserId":"a","amountCents":4200}],"overdue":true}"#
        let transport = StubTransport(json: json)
        let settlement = try await APIFixtures.client(transport: transport).tripSettlement(householdId: "t 1")
        #expect(transport.sent.first?.httpMethod == "GET")
        #expect(
            transport.sent.first?.url?.absoluteString
                == "https://penny.example.test/api/households/t%201/trip-settlement")
        #expect(settlement.overdue)
        #expect(settlement.reimbursements.map(\.id) == ["r1"])
        #expect(settlement.balance(of: "a") == 4200)
        #expect(settlement.balance(of: nil) == 0)
        #expect(settlement.suggestions == [WireTransfer(fromUserId: "b", toUserId: "a", amountCents: 4200)])
    }

    @Test("whenRecordingATripPayment_APIClient_ShouldPostTheTransferToTheTripRoute")
    func record() async throws {
        let transport = StubTransport(
            status: 201,
            json:
                #"{"reimbursement":{"id":"r2","householdId":"t1","month":"2026-11","fromUserId":"b","toUserId":"a","amountCents":4200,"createdBy":"b","createdAt":2}}"#
        )
        let recorded = try await APIFixtures.client(transport: transport).recordTripPayment(
            householdId: "t1", transfer: WireTransfer(fromUserId: "b", toUserId: "a", amountCents: 4200))
        #expect(recorded.id == "r2")
        let sent = try #require(transport.sent.first)
        #expect(sent.httpMethod == "POST")
        #expect(sent.url?.path == "/api/households/t1/trip-settlement/reimbursements")
        let body = try APIFixtures.object(sent.httpBody)
        #expect(body["fromUserId"] as? String == "b")
        #expect(body["toUserId"] as? String == "a")
        #expect(body["amountCents"] as? Int == 4200)
    }

    @Test("whenTheHouseholdIsNotATrip_APIClient_ShouldReportNotFound")
    func notATrip() async throws {
        let transport = StubTransport(status: 404, json: #"{"error":"Trip not found."}"#)
        await #expect(throws: APIError.self) {
            _ = try await APIFixtures.client(transport: transport).tripSettlement(householdId: "h1")
        }
    }
}

@Suite("Trip settlement rules")
struct TripSettlementRulesTests {
    @Test("whenAHouseholdMonthIsListedOverdue_HouseholdSettlement_ShouldBeOverdue")
    func monthOverdue() throws {
        let october = try #require(MonthKey("2026-10"))
        let recap = WireMonthRecap(
            month: "2026-10", balances: [WireBalance(userId: "a", balanceCents: 0)], overdueMonths: ["2026-10"])
        let settlement = HouseholdSettlement(recap: recap, month: october)
        #expect(settlement.scope == .month(october))
        #expect(settlement.overdue)
        #expect(!settlement.isTrip)
        #expect(settlement.isSettled, "no suggestions with someone's balance is settled")
    }

    @Test("whenATripEndedWithSuggestions_HouseholdSettlement_ShouldBeAnOverdueTrip")
    func tripOverdue() {
        let settlement = HouseholdSettlement(
            trip: WireTripSettlement(
                balances: [WireBalance(userId: "a", balanceCents: 10)],
                suggestions: [WireTransfer(fromUserId: "b", toUserId: "a", amountCents: 10)], overdue: true))
        #expect(settlement.isTrip)
        #expect(settlement.overdue)
        #expect(!settlement.isSettled)
        #expect(settlement.balance(of: "a") == 10)
        #expect(!HouseholdSettlement(trip: WireTripSettlement()).isSettled, "nobody shared anything yet")
    }

    @Test("whenATripShareIsClosed_ShareStatus_ShouldSettleWithTheTrip")
    func closedLabel() {
        #expect(ShareStatus.monthly.label(isTrip: true) == "Settles with the trip")
        #expect(ShareStatus.monthly.label == "Settles with the month")
        #expect(ShareStatus.unpaid.label(isTrip: true) == "Not repaid yet")
    }
}

@Suite("Trip settlement on the page model")
@MainActor
struct TripSettlementModelTests {
    @Test("whenATripLoads_HouseholdModel_ShouldReadTheWholeTripInsteadOfTheMonth")
    func readsTrip() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        let before = fake.calls.count
        await model.refresh()
        let calls = Array(fake.calls.dropFirst(before))
        #expect(calls.contains("tripSettlement"))
        #expect(!calls.contains("monthRecap"), "a trip has no month to read")
        #expect(model.isTrip)
        #expect(model.recap == nil)
        #expect(model.overdueRecaps.isEmpty, "a trip has no overdue months")
        #expect(model.settlement?.scope == .trip)
        #expect(model.settlement?.suggestions == [TripSettlementFixtures.beaPays, TripSettlementFixtures.camPays])
        #expect(model.viewerBalance == 42_000)
    }

    @Test("whenATripOpensBeforeTheListIsRead_HouseholdModel_ShouldStillShowTheWholeTrip")
    func readsTripWithoutList() async {
        let fake = TripSettlementFixtures.server()
        let model = HouseholdModel(
            id: TripSettlementFixtures.tripId, service: fake, email: FakeHouseholds.email,
            month: FakeHouseholds.november)
        await model.refresh()
        #expect(model.load == .loaded)
        #expect(model.settlement?.isTrip == true)
        #expect(model.viewerBalance == 42_000, "the whole trip's, never November's 2,000")
        #expect(model.recap == nil)
    }

    @Test("whenTheTripSettlementIsGoneForAFormerMember_HouseholdModel_ShouldShowNothingToSettle")
    func notFound() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        fake.fail("tripSettlement", with: .notFound(message: "Trip not found."))
        await model.refresh()
        #expect(model.load == .loaded)
        #expect(model.settlement?.balances.isEmpty == true)
    }

    @Test("whenTheTripSettlementFails_HouseholdModel_ShouldSayWhy")
    func failure() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        fake.fail("tripSettlement", with: .offline)
        await model.refresh()
        #expect(model.load.failure?.kind == .offline)
    }

    @Test("whenRecordingATripPayment_HouseholdModel_ShouldRecordForTheWholeTripAndReadItAgain")
    func records() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        await model.refresh()
        guard case .recorded(let recorded) = await model.recordTrip(TripSettlementFixtures.beaPays) else {
            Issue.record("the suggested trip payment should record")
            return
        }
        #expect(recorded.amountCents == 40_000)
        #expect(fake.calls.contains("recordTripPayment"))
        #expect(!fake.calls.contains("recordMonthlyPayment"), "a trip never records a month")
        #expect(model.settlement?.suggestions == [TripSettlementFixtures.camPays], "read again after recording")
        #expect(model.writeCount == 1)
    }

    @Test("whenATripSuggestionChanged_HouseholdModel_ShouldRecordNothingAndShowTheCurrentSuggestions")
    func stale() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        await model.refresh()
        // Someone else recorded Bea's payment after the sheet opened.
        fake.state.withLock { state in
            state.tripSettlements[TripSettlementFixtures.tripId]?.suggestions = [TripSettlementFixtures.camPays]
        }
        guard case .stale(let current) = await model.recordTrip(TripSettlementFixtures.beaPays) else {
            Issue.record("expected stale")
            return
        }
        #expect(current == [TripSettlementFixtures.camPays])
        #expect(model.settlement?.suggestions == [TripSettlementFixtures.camPays])
        #expect(model.writeCount == 0, "nothing was recorded")
        guard case .recorded = await model.recordTrip(current[0]) else {
            Issue.record("the current suggestion should record")
            return
        }
        #expect(model.settlement?.isSettled == true)
    }

    @Test("whenRecordingATripPaymentFails_HouseholdModel_ShouldSayWhyWithoutReading")
    func recordFails() async throws {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: TripSettlementFixtures.tripId))
        await model.refresh()
        fake.fail("recordTripPayment", with: .offline)
        guard case .failed(let failure) = await model.recordTrip(TripSettlementFixtures.beaPays) else {
            Issue.record("expected a failure")
            return
        }
        #expect(failure.kind == .offline)
        #expect(model.settlement?.suggestions.count == 2)
    }

    @Test("whenAHouseholdLoads_HouseholdModel_ShouldKeepSettlingByMonth")
    func householdUnchanged() async throws {
        let fake = FakeHouseholds.standard()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        let model = try #require(directory.model(for: FakeHouseholds.home))
        await model.refresh()
        #expect(!fake.calls.contains("tripSettlement"), "a household has no trip settlement")
        #expect(!model.isTrip)
        #expect(model.settlement?.scope == .month(FakeHouseholds.november))
        #expect(model.viewerBalance == 6000)
        #expect(model.tripSettlement == nil)
    }

    @Test("whenTheListLoads_HouseholdDirectory_ShouldShowATripsBalanceForTheWholeTrip")
    func directoryBalance() async {
        let fake = TripSettlementFixtures.server()
        let directory = TripSettlementFixtures.directory(fake)
        await directory.refresh()
        #expect(directory.balances[TripSettlementFixtures.tripId] == 42_000)
        #expect(!fake.calls.contains("monthRecap"))
    }
}
