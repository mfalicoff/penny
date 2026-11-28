using System.Net;
using System.Text.Json;
using Penny.Backend.Application.Accounts;
using Penny.Backend.Application.Households;
using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Controllers;

// Whole-trip settlement (contract 2.7.0) against real PostgreSQL: GET
// .../trip-settlement, POST .../trip-settlement/reimbursements, the month endpoints on
// a trip, closed individual payments, and leave, removal, archive and account deletion
// with whole-trip balances. All data is synthetic.
public sealed class TripSettlementTests(ApiFixture fixture) : SettlementTestBase(fixture)
{
    // The trip runs from Sep 28 to Oct 3, 2026, across two months.
    private static readonly DateTimeOffset AfterTrip = new(2026, 10, 4, 0, 0, 0, TimeSpan.Zero);

    private static string TripPath(string householdId) =>
        $"/api/households/{householdId}/trip-settlement";

    private static string TripReimbursementsPath(string householdId) =>
        TripPath(householdId) + "/reimbursements";

    private Task<JsonElement> SettlementAsync(string householdId, string token) =>
        ExpectAsync(HttpMethod.Get, TripPath(householdId), token, HttpStatusCode.OK);

    private async Task<JsonElement> ReimburseTripAsync(
        string householdId,
        string token,
        string fromUserId,
        string toUserId,
        long amountCents
    ) =>
        (
            await ExpectAsync(
                HttpMethod.Post,
                TripReimbursementsPath(householdId),
                token,
                HttpStatusCode.Created,
                Transfer(fromUserId, toUserId, amountCents)
            )
        ).GetProperty("reimbursement");

    // Alex creates the trip on Sep 28, 2026 at noon UTC; bea and cam join.
    private async Task<(
        string Alex,
        string AlexId,
        string Bea,
        string BeaId,
        string Cam,
        string CamId,
        string Trip
    )> TripAsync()
    {
        var (alex, alexId) = await AccountAsync("alex@example.test");
        var (bea, beaId) = await AccountAsync("bea@example.test");
        var (cam, camId) = await AccountAsync("cam@example.test");
        At(Noon);
        var trip = Id(await CreateTripAsync(alex, "2026-09-28", "2026-10-03"));
        await AdmitAsync(trip, alex, bea);
        await AdmitAsync(trip, alex, cam);
        // The clock moves past the synthetic sessions' 30 days in some tests.
        await Fixture.SqlAsync(
            "UPDATE penny.sessions SET expires_at = TIMESTAMPTZ '2099-01-01 00:00:00+00'",
            Ct
        );
        return (alex, alexId, bea, beaId, cam, camId, trip);
    }

    // Alex pays 90.00 on Sep 29, bea pays 60.00 on Oct 2, split equally among three.
    private async Task<(JsonElement September, JsonElement October)> SpendAsync(
        string trip,
        string alex,
        string alexId,
        string bea,
        string beaId
    ) =>
        (
            await CreateExpenseAsync(trip, alex, Expense(9000, alexId, "2026-09-29")),
            await CreateExpenseAsync(trip, bea, Expense(6000, beaId, "2026-10-02"))
        );

    [Fact]
    public async Task whenTripSpansMonths_TripSettlement_ShouldAddUpTheWholeTrip()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        await SpendAsync(trip, alex, alexId, bea, beaId);

        var settlement = await SettlementAsync(trip, cam);
        settlement.GetProperty("reimbursements").GetArrayLength().ShouldBe(0);
        var balances = Balances(settlement);
        balances.Count.ShouldBe(3);
        balances[alexId].ShouldBe(4000);
        balances[beaId].ShouldBe(1000);
        balances[camId].ShouldBe(-5000);
        settlement
            .GetProperty("balances")
            .EnumerateArray()
            .Select(balance => balance.GetProperty("userId").GetString())
            .ShouldBe(new[] { alexId, beaId, camId }.Order(StringComparer.Ordinal));
        Suggestions(settlement).ShouldBe([(camId, alexId, 4000L), (camId, beaId, 1000L)]);
        settlement.GetProperty("overdue").GetBoolean().ShouldBeFalse();
        settlement.TryGetProperty("overdueMonths", out _).ShouldBeFalse();

        // Overdue once the trip's end date is before today (UTC).
        At(AfterTrip.AddMilliseconds(-1));
        (await SettlementAsync(trip, bea)).GetProperty("overdue").GetBoolean().ShouldBeFalse();
        At(AfterTrip);
        (await SettlementAsync(trip, bea)).GetProperty("overdue").GetBoolean().ShouldBeTrue();
    }

    [Fact]
    public async Task whenTripHasNotEnded_ReimburseTrip_ShouldRecordBeforeMonthEnd()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        await SpendAsync(trip, alex, alexId, bea, beaId);
        // Sep 28: before September's last day and before the trip has even ended.
        At(Noon.AddHours(1));

        var first = await ReimburseTripAsync(trip, cam, camId, alexId, 4000);
        first.GetProperty("householdId").GetString().ShouldBe(trip);
        // Stored in the current UTC month.
        first.GetProperty("month").GetString().ShouldBe("2026-09");
        first.GetProperty("fromUserId").GetString().ShouldBe(camId);
        first.GetProperty("toUserId").GetString().ShouldBe(alexId);
        first.GetProperty("amountCents").GetInt64().ShouldBe(4000);
        first.GetProperty("createdBy").GetString().ShouldBe(camId);
        first.GetProperty("createdAt").GetInt64().ShouldBe(Millis(Noon.AddHours(1)));
        first.TryGetProperty("expenseId", out _).ShouldBeFalse();

        var partial = await SettlementAsync(trip, alex);
        Id(partial.GetProperty("reimbursements").EnumerateArray().Single()).ShouldBe(Id(first));
        Balances(partial)[alexId].ShouldBe(0);
        Suggestions(partial).ShouldBe([(camId, beaId, 1000L)]);

        // In October, the creditor records the rest; it is stored in October.
        At(October);
        var second = await ReimburseTripAsync(trip, bea, camId, beaId, 1000);
        second.GetProperty("month").GetString().ShouldBe("2026-10");
        var settled = await SettlementAsync(trip, cam);
        settled
            .GetProperty("reimbursements")
            .EnumerateArray()
            .Select(Id)
            .ShouldBe([Id(first), Id(second)]);
        Balances(settled).Values.ShouldAllBe(cents => cents == 0);
        Suggestions(settled).ShouldBeEmpty();
        At(AfterTrip);
        (await SettlementAsync(trip, cam)).GetProperty("overdue").GetBoolean().ShouldBeFalse();

        // The same audit and push outbox as a monthly reimbursement.
        (
            await CountAsync(
                $"SELECT count(*) FROM penny.household_audit WHERE household_id = '{trip}' AND action = 'reimbursement.created' AND expense_id IS NULL AND NOT after_json ? 'expenseId'"
            )
        ).ShouldBe(2L);
        (
            await CountAsync(
                $"SELECT count(*) FROM penny.push_outbox o JOIN penny.household_audit a ON a.id = o.entity_id WHERE o.household_id = '{trip}' AND o.event_type = 'reimbursement.created' AND o.payload->>'eventId' = a.id AND o.payload->>'month' = a.after_json->>'month' AND NOT o.payload ? 'expenseId' AND o.user_id <> a.actor_id"
            )
        ).ShouldBe(4L);
    }

    [Fact]
    public async Task whenSuggestionIsStale_ReimburseTrip_ShouldRefuseInOrder()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        await SpendAsync(trip, alex, alexId, bea, beaId);
        var path = TripReimbursementsPath(trip);

        await ExpectErrorAsync(
            HttpMethod.Post,
            path,
            cam,
            HttpStatusCode.BadRequest,
            HouseholdService.InvalidData,
            new { fromUserId = camId, toUserId = alexId }
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            path,
            cam,
            HttpStatusCode.BadRequest,
            SettlementService.SameMember,
            Transfer(camId, camId, 4000)
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            path,
            bea,
            HttpStatusCode.Forbidden,
            SettlementService.NotInvolved,
            Transfer(camId, alexId, 4000)
        );
        // A monthly suggestion (September alone: cam owes alex 30.00) is not the trip's.
        await ExpectErrorAsync(
            HttpMethod.Post,
            path,
            cam,
            HttpStatusCode.Conflict,
            SettlementService.NotSuggested,
            Transfer(camId, alexId, 3000)
        );
        await ReimburseTripAsync(trip, cam, camId, alexId, 4000);
        // The second of two identical submissions finds nothing left to match.
        await ExpectErrorAsync(
            HttpMethod.Post,
            path,
            alex,
            HttpStatusCode.Conflict,
            SettlementService.NotSuggested,
            Transfer(camId, alexId, 4000)
        );
        (
            await CountAsync(
                $"SELECT count(*) FROM penny.household_reimbursements WHERE household_id = '{trip}'"
            )
        ).ShouldBe(1L);
    }

    [Fact]
    public async Task whenHouseholdIsNotATrip_TripSettlement_ShouldReturnNotFound()
    {
        var (alex, alexId, bea, beaId, _, _, home) = await HomeAsync();
        await CreateExpenseAsync(home, alex, Expense(9000, alexId));

        await ExpectErrorAsync(
            HttpMethod.Get,
            TripPath(home),
            bea,
            HttpStatusCode.NotFound,
            SettlementService.TripNotFound
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            TripReimbursementsPath(home),
            bea,
            HttpStatusCode.NotFound,
            SettlementService.TripNotFound,
            Transfer(beaId, alexId, 3000)
        );
        // The membership check comes first: an outsider learns nothing about the trip.
        var trip = Id(await CreateTripAsync(alex, "2026-09-28", "2026-10-03"));
        var (outsider, outsiderId) = await AccountAsync("outsider@example.test");
        await ExpectErrorAsync(
            HttpMethod.Get,
            TripPath(trip),
            outsider,
            HttpStatusCode.NotFound,
            HouseholdService.NotFound
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            TripReimbursementsPath(trip),
            outsider,
            HttpStatusCode.NotFound,
            HouseholdService.NotFound,
            Transfer(outsiderId, alexId, 3000)
        );
        (
            await CountAsync(
                $"SELECT count(*) FROM penny.household_reimbursements WHERE household_id IN ('{home}', '{trip}')"
            )
        ).ShouldBe(0L);
    }

    [Fact]
    public async Task whenOlderAppUsesMonths_MonthEndpoints_ShouldSettleTheWholeTrip()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        var (september, october) = await SpendAsync(trip, alex, alexId, bea, beaId);

        // September's expenses, with the whole trip's balances and suggestions.
        var recap = await RecapAsync(trip, cam, "2026-09");
        recap.GetProperty("expenses").EnumerateArray().Select(Id).ShouldBe([Id(september)]);
        Balances(recap)[camId].ShouldBe(-5000);
        Suggestions(recap).ShouldBe([(camId, alexId, 4000L), (camId, beaId, 1000L)]);
        recap.GetProperty("overdue").GetBoolean().ShouldBeFalse();
        OverdueMonths(recap).ShouldBeEmpty();
        (await RecapAsync(trip, cam, "2026-10"))
            .GetProperty("expenses")
            .EnumerateArray()
            .Select(Id)
            .ShouldBe([Id(october)]);

        // The month path follows the trip rule: no month-end cutoff (October's last day
        // is weeks away), whole-trip suggestions only, and the path month is stored.
        await ExpectErrorAsync(
            HttpMethod.Post,
            ReimbursementsPath(trip, "2026-10"),
            cam,
            HttpStatusCode.Conflict,
            SettlementService.NotSuggested,
            Transfer(camId, alexId, 3000)
        );
        var recorded = await ReimburseAsync(trip, cam, "2026-10", camId, alexId, 4000);
        recorded.GetProperty("month").GetString().ShouldBe("2026-10");
        var october2 = await RecapAsync(trip, cam, "2026-10");
        Id(october2.GetProperty("reimbursements").EnumerateArray().Single()).ShouldBe(Id(recorded));
        Suggestions(october2).ShouldBe([(camId, beaId, 1000L)]);
        (await RecapAsync(trip, cam, "2026-09"))
            .GetProperty("reimbursements")
            .GetArrayLength()
            .ShouldBe(0);

        // After the trip, the month recap is overdue while the trip still has a
        // suggestion, but lists no overdue months.
        At(AfterTrip);
        var late = await RecapAsync(trip, bea, "2026-09");
        late.GetProperty("overdue").GetBoolean().ShouldBeTrue();
        OverdueMonths(late).ShouldBeEmpty();
    }

    [Fact]
    public async Task whenTripHasAWholeTripReimbursement_Payments_ShouldClose()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        var (september, october) = await SpendAsync(trip, alex, alexId, bea, beaId);
        (await GetExpenseAsync(trip, Id(october), cam))
            .GetProperty("paymentsClosed")
            .GetBoolean()
            .ShouldBeFalse();
        // An individual payment is fine before any whole-trip reimbursement, and does
        // not close payments itself.
        (
            await ExpectAsync(
                HttpMethod.Post,
                ExpensePath(trip, Id(september)) + "/payments",
                cam,
                HttpStatusCode.Created,
                new { fromUserId = camId, revision = 0 }
            )
        )
            .GetProperty("expense")
            .GetProperty("paymentsClosed")
            .GetBoolean()
            .ShouldBeFalse();
        var settlement = await SettlementAsync(trip, cam);
        Suggestions(settlement)
            .ShouldBe([(camId, alexId, 1000L), (camId, beaId, 1000L)], ignoreOrder: true);

        // A reimbursement stored in September closes payments on October's expense too.
        await ReimburseTripAsync(trip, cam, camId, alexId, 1000);
        foreach (var expense in new[] { september, october })
            (await GetExpenseAsync(trip, Id(expense), bea))
                .GetProperty("paymentsClosed")
                .GetBoolean()
                .ShouldBeTrue();
        (await ListExpensesAsync(trip, bea)).ShouldAllBe(expense =>
            expense.GetProperty("paymentsClosed").GetBoolean()
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            ExpensePath(trip, Id(october)) + "/payments",
            cam,
            HttpStatusCode.Conflict,
            SharedExpenseService.PaymentsClosed,
            new { fromUserId = camId, revision = 0 }
        );
    }

    [Fact]
    public async Task whenTripDebtCrossesMonths_LeaveAndArchive_ShouldUseTheWholeTrip()
    {
        var (alex, alexId, bea, beaId, cam, camId, trip) = await TripAsync();
        // September: bea owes alex 40.00. October: alex owes bea 40.00. Each month has a
        // debt, but across the trip they cancel; cam takes no part.
        await CreateExpenseAsync(
            trip,
            alex,
            Expense(4000, alexId, "2026-09-29", Exact((beaId, 4000), (alexId, 0), (camId, 0)))
        );
        await CreateExpenseAsync(
            trip,
            bea,
            Expense(4000, beaId, "2026-10-02", Exact((alexId, 4000), (beaId, 0), (camId, 0)))
        );
        // Across the trip nothing is owed, though neither month nets on its own.
        var settlement = await SettlementAsync(trip, alex);
        Balances(settlement).Values.ShouldAllBe(cents => cents == 0);
        Suggestions(settlement).ShouldBeEmpty();
        Suggestions(await RecapAsync(trip, alex, "2026-09")).ShouldBeEmpty();

        // A later October expense leaves bea owing alex across the trip.
        await CreateExpenseAsync(
            trip,
            alex,
            Expense(2000, alexId, "2026-10-03", Exact((beaId, 2000), (alexId, 0), (camId, 0)))
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            $"/api/households/{trip}/leave",
            bea,
            HttpStatusCode.Conflict,
            HouseholdService.UnsettledExit
        );
        await ExpectErrorAsync(
            HttpMethod.Delete,
            $"/api/households/{trip}/members/{beaId}",
            alex,
            HttpStatusCode.Conflict,
            HouseholdService.UnsettledExit
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            $"/api/households/{trip}/archive",
            alex,
            HttpStatusCode.Conflict,
            HouseholdService.UnsettledArchive
        );
        await ExpectErrorAsync(
            HttpMethod.Post,
            "/api/account/delete",
            bea,
            HttpStatusCode.Conflict,
            AccountDeletionService.Unsettled("Coast"),
            new { password = TestPassword }
        );
        // Cam has no balance: they may leave whatever the others owe.
        await ExpectAsync(HttpMethod.Post, $"/api/households/{trip}/leave", cam, HttpStatusCode.OK);

        // Settling the whole trip, in a month without the debt, lets bea go.
        At(October);
        await ReimburseTripAsync(trip, bea, beaId, alexId, 2000);
        await ExpectAsync(HttpMethod.Post, $"/api/households/{trip}/leave", bea, HttpStatusCode.OK);
        await ExpectAsync(
            HttpMethod.Post,
            $"/api/households/{trip}/archive",
            alex,
            HttpStatusCode.OK
        );

        // Archived trips stay readable to current and former members, and a former
        // member sees only their own rows, without a month limit.
        At(AfterTrip.AddDays(40));
        Suggestions(await SettlementAsync(trip, alex)).ShouldBeEmpty();
        var former = await SettlementAsync(trip, bea);
        former.GetProperty("reimbursements").GetArrayLength().ShouldBe(1);
        Balances(former).Values.ShouldAllBe(cents => cents == 0);
        var camView = await SettlementAsync(trip, cam);
        // Cam had shares (zero) in every expense, and left before the reimbursement.
        camView.GetProperty("reimbursements").GetArrayLength().ShouldBe(0);
        Balances(camView)[camId].ShouldBe(0);
        await ExpectErrorAsync(
            HttpMethod.Post,
            TripReimbursementsPath(trip),
            alex,
            HttpStatusCode.NotFound,
            HouseholdService.NotFound,
            Transfer(beaId, alexId, 1)
        );
    }
}
