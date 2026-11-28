using System.Net;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Npgsql;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Households;
using Penny.Backend.Application.Rates;
using Penny.Backend.Domain.Ledgers;
using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Controllers;

// The server finalises provisional rates on shared expenses (MAZ-151 phase 3,
// docs/reference/shared-expenses.md#provisional-rates) against real PostgreSQL: Bea's
// museum tickets in the euro trip are paid in Canadian dollars on Tuesday, before
// Tuesday's publication, so they carry Monday's rate provisionally until it is published.
// Settled amounts never move, and an edit racing the finaliser never loses. All data is
// synthetic.
public sealed class SharedRateFinalizerTests(ApiFixture fixture) : EuroTripTestBase(fixture)
{
    private const int Rounds = 6;

    private async Task<JsonElement> MuseumAsync(string trip, string token, string payerId)
    {
        var museum = await CreateExpenseAsync(trip, token, Museum(payerId));
        museum.GetProperty("rateStatus").GetString().ShouldBe("provisional");
        return museum;
    }

    private static void ShouldBeFinal(JsonElement expense, long amount = 10000)
    {
        expense.GetProperty("rate").GetString().ShouldBe(TuesdayRate);
        expense.GetProperty("rateStatus").GetString().ShouldBe("published");
        expense.GetProperty("rateDate").GetString().ShouldBe("2026-11-10");
        expense.GetProperty("originalAmount").GetInt64().ShouldBe(amount);
        var total = expense.GetProperty("totalCents").GetInt64();
        total.ShouldBe(Convert(amount, TuesdayRate));
        Amounts(expense).Sum().ShouldBe(total);
    }

    [Fact]
    public async Task whenRateIsPublished_Finalizer_ShouldReplaceTheProvisionalRate()
    {
        await SeedRatesAsync();
        var (alex, alexId, bea, beaId, trip) = await EuroTripAsync();
        var museum = await MuseumAsync(trip, bea, beaId);
        var dinner = await CreateExpenseAsync(trip, alex, Dinner(alexId));

        // Tuesday isn't published yet: nothing to do.
        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(0, 0, 0));
        await PublishTuesdayAsync();
        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(1, 0, 0));

        // 100.00 CAD at 0.68306 is 68.31 EUR, split equally again (34.16 to the lower id).
        var final = await GetExpenseAsync(trip, Id(museum), alex);
        ShouldBeFinal(final);
        final.GetProperty("totalCents").GetInt64().ShouldBe(6831);
        Amounts(final).Order().ShouldBe([3415L, 3416L]);
        final.GetProperty("revision").GetInt64().ShouldBe(1);
        // Who last saved it stays the same; only the rate changed.
        final.GetProperty("updatedBy").GetString().ShouldBe(beaId);
        final.GetProperty("title").GetString().ShouldBe("Museum");
        // Each member's home amounts follow: Bea's at Tuesday's published rate too.
        var beaShare = Shares(final)[beaId];
        ShouldBeHome(
            await GetExpenseAsync(trip, Id(museum), bea),
            "USD",
            7384,
            Currencies.ProportionHalfUp(beaShare, 6831, 7384),
            "0.738388",
            "published",
            "2026-11-10"
        );
        ShouldBeHome(
            final,
            "CAD",
            10000,
            Currencies.ProportionHalfUp(Shares(final)[alexId], 6831, 10000)
        );
        // Dinner was published already.
        (await GetExpenseAsync(trip, Id(dinner), alex))
            .GetProperty("revision")
            .GetInt64()
            .ShouldBe(0);

        // One audit row by the member who saved the rate, with both versions; no push.
        (await AuditCountAsync(trip, SharedRateFinalizer.Action)).ShouldBe(1);
        (
            await ScalarAsync(
                $"SELECT concat_ws(',', actor_id, before_json->>'rateStatus', before_json->>'totalCents', after_json->>'rateStatus', after_json->>'totalCents', after_json->>'rate') FROM penny.household_audit WHERE expense_id = '{Id(museum)}' AND action = '{SharedRateFinalizer.Action}'"
            )
        ).ShouldBe($"{beaId},provisional,6824,published,6831,{TuesdayRate}");
        (
            await CountAsync(
                $"SELECT count(*) FROM penny.push_outbox WHERE entity_id = '{Id(museum)}' AND event_type = '{SharedRateFinalizer.Action}'"
            )
        ).ShouldBe(0);
        // Search shows the new total and rate.
        var found = Find(
            (await SearchAsync(bea, new { query = "", source = "shared" }))
                .GetProperty("items")
                .EnumerateArray()
                .Select(item => item.GetProperty("entry")),
            "Museum"
        );
        found.GetProperty("totalCents").GetInt64().ShouldBe(6831);
        found.GetProperty("rateStatus").GetString().ShouldBe("published");
        ShouldBeHome(
            found,
            "USD",
            7384,
            Currencies.ProportionHalfUp(beaShare, 6831, 7384),
            "0.738388",
            "published",
            "2026-11-10"
        );

        // A second pass, or another process, changes nothing.
        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(0, 0, 0));
        (await GetExpenseAsync(trip, Id(museum), alex))
            .GetProperty("revision")
            .GetInt64()
            .ShouldBe(1);
    }

    [Fact]
    public async Task whenSplitExactly_Finalizer_ShouldKeepEachSharesProportion()
    {
        await SeedRatesAsync(tuesday: true);
        var (_, alexId, bea, beaId, trip) = await EuroTripAsync();
        var museum = await CreateExpenseAsync(
            trip,
            bea,
            Museum(beaId, split: Exact((alexId, 5000), (beaId, 1824)))
        );

        (await Finalizer.RunOnceAsync(Ct)).Finalized.ShouldBe(1);

        var final = await GetExpenseAsync(trip, Id(museum), bea);
        ShouldBeFinal(final);
        final.GetProperty("splitMode").GetString().ShouldBe("exact");
        // 50.00 and 18.24 of 68.24, carried to 68.31: 50.0513… and 18.2587… → 50.05, 18.26.
        Shares(final)[alexId].ShouldBe(5005);
        Shares(final)[beaId].ShouldBe(1826);
    }

    [Fact]
    public async Task whenAmountsAreSettled_Finalizer_ShouldKeepTheProvisionalRate()
    {
        await SeedRatesAsync(tuesday: true);
        var (alex, alexId, bea, beaId, trip) = await EuroTripAsync();
        // A share paid against the expense.
        var paid = await MuseumAsync(trip, bea, beaId);
        using (
            var payment = await SendAsync(
                HttpMethod.Post,
                ExpensePath(trip, Id(paid)) + "/payments",
                alex,
                new { fromUserId = alexId, revision = 0 }
            )
        )
            payment.StatusCode.ShouldBe(HttpStatusCode.Created);
        var open = await MuseumAsync(trip, bea, beaId);

        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(1, 1, 0));
        var kept = await GetExpenseAsync(trip, Id(paid), alex);
        kept.GetProperty("rateStatus").GetString().ShouldBe("provisional");
        kept.GetProperty("rate").GetString().ShouldBe("0.682361");
        kept.GetProperty("totalCents").GetInt64().ShouldBe(6824);
        kept.GetProperty("revision").GetInt64().ShouldBe(1);
        ShouldBeFinal(await GetExpenseAsync(trip, Id(open), alex));

        // A trip settled by a reimbursement (here in October, a month of the trip): every
        // expense of the trip keeps its amounts.
        var later = await MuseumAsync(trip, bea, beaId);
        await AddReimbursementAsync(trip, "2026-10", alexId, beaId, 100);
        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(0, 2, 0));
        (await GetExpenseAsync(trip, Id(later), alex))
            .GetProperty("rateStatus")
            .GetString()
            .ShouldBe("provisional");
        (await AuditCountAsync(trip, SharedRateFinalizer.Action)).ShouldBe(1);
    }

    [Fact]
    public async Task whenMonthHasMonthlyReimbursement_Finalizer_ShouldKeepTheProvisionalRate()
    {
        await SeedRatesAsync(tuesday: true);
        var (alex, alexId) = await AccountAsync("alex@example.test");
        var (bea, beaId) = await AccountAsync("bea@example.test");
        At(new DateTimeOffset(2026, 11, 1, 12, 0, 0, TimeSpan.Zero));
        var created = await ExpectAsync(
            HttpMethod.Post,
            "/api/households",
            alex,
            HttpStatusCode.Created,
            new { name = "Flat", currency = "EUR" }
        );
        var home = Id(created.GetProperty("household"));
        await AdmitAsync(home, alex, bea);
        var settled = await CreateExpenseAsync(home, bea, Museum(beaId));
        await AddReimbursementAsync(home, "2026-11", alexId, beaId, 100);

        (await Finalizer.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(0, 1, 0));
        var kept = await GetExpenseAsync(home, Id(settled), alex);
        kept.GetProperty("paymentsClosed").GetBoolean().ShouldBeTrue();
        kept.GetProperty("rateStatus").GetString().ShouldBe("provisional");
        kept.GetProperty("revision").GetInt64().ShouldBe(0);
    }

    [Fact]
    public async Task whenRatesAreTurnedOff_Finalizer_ShouldDoNothing()
    {
        await SeedRatesAsync(tuesday: true);
        var (_, _, bea, beaId, trip) = await EuroTripAsync();
        var museum = await MuseumAsync(trip, bea, beaId);
        var off = new SharedRateFinalizer(
            Fixture.Factory.Services.GetRequiredService<ISharedExpenseRepository>(),
            Fixture.Factory.Services.GetRequiredService<IExchangeRateRepository>(),
            new ExchangeRateSettings(
                false,
                ExchangeRateSettings.DefaultHistoryUri,
                ExchangeRateSettings.DefaultRecentUri
            ),
            TimeProvider.System
        );
        (await off.RunOnceAsync(Ct)).ShouldBe(new RateFinalization(0, 0, 0));
        (await GetExpenseAsync(trip, Id(museum), bea))
            .GetProperty("rateStatus")
            .GetString()
            .ShouldBe("provisional");
    }

    [Fact]
    public async Task whenRateIsEditedWhileFinalizerWaits_Finalizer_ShouldKeepTheEditedRate()
    {
        await SeedRatesAsync(tuesday: true);
        var (_, _, bea, beaId, trip) = await EuroTripAsync();
        var museum = await MuseumAsync(trip, bea, beaId);

        await using (var blocker = await Fixture.Admin.OpenConnectionAsync(Ct))
        {
            await using var transaction = await blocker.BeginTransactionAsync(Ct);
            await ExecuteAsync(
                blocker,
                transaction,
                $"SELECT 1 FROM penny.households WHERE id = '{trip}' FOR UPDATE"
            );
            // The finaliser read the candidate and waits for the household lock; meanwhile
            // the person types their own rate.
            var run = Task.Run(() => Finalizer.RunOnceAsync(Ct), Ct);
            await WaitForLockWaitAsync();
            await ExecuteAsync(
                blocker,
                transaction,
                $"UPDATE penny.household_expenses SET rate = '0.7', rate_status = 'edited', rate_date = NULL, total_cents = 7000, revision = revision + 1 WHERE id = '{Id(museum)}'"
            );
            await ExecuteAsync(
                blocker,
                transaction,
                $"UPDATE penny.household_splits SET amount_cents = 3500 WHERE expense_id = '{Id(museum)}'"
            );
            await transaction.CommitAsync(Ct);
            (await run).ShouldBe(new RateFinalization(0, 0, 1));
        }
        var edited = await GetExpenseAsync(trip, Id(museum), bea);
        edited.GetProperty("rateStatus").GetString().ShouldBe("edited");
        edited.GetProperty("rate").GetString().ShouldBe("0.7");
        edited.GetProperty("totalCents").GetInt64().ShouldBe(7000);
        (await AuditCountAsync(trip, SharedRateFinalizer.Action)).ShouldBe(0);
    }

    [Fact]
    public async Task whenEditRacesFinalizer_Finalizer_ShouldNeverLoseEitherChange()
    {
        await SeedRatesAsync(tuesday: true);
        var (_, _, bea, beaId, trip) = await EuroTripAsync();
        for (var round = 0; round < Rounds; round++)
        {
            var museum = await MuseumAsync(trip, bea, beaId);
            // Bea corrects the amount (still at Monday's rate, provisionally) while the
            // rates worker finalises.
            var edit = WithRevision(Museum(beaId, amount: 20000), 0);
            edit["title"] = JsonSerializer.SerializeToElement("Museum and café");
            var results = await Task.WhenAll(
                OutcomeAsync(SendAsync(HttpMethod.Put, ExpensePath(trip, Id(museum)), bea, edit)),
                Task.Run(
                    async () =>
                    {
                        await Finalizer.RunOnceAsync(Ct);
                        return (HttpStatusCode.OK, (string?)null);
                    },
                    Ct
                )
            );
            var edited = results[0].Item1 == HttpStatusCode.OK;
            if (!edited)
            {
                // The finaliser committed first: the edit's revision is stale.
                results[0].Item1.ShouldBe(HttpStatusCode.Conflict);
                results[0].Item2.ShouldBe(SharedExpenseService.Changed);
            }
            // An edit that landed first is finalised by this pass or the next.
            await Finalizer.RunOnceAsync(Ct);
            var final = await GetExpenseAsync(trip, Id(museum), bea);
            ShouldBeFinal(final, edited ? 20000 : 10000);
            final.GetProperty("title").GetString().ShouldBe(edited ? "Museum and café" : "Museum");
            final.GetProperty("revision").GetInt64().ShouldBe(edited ? 2 : 1);
            (
                await CountAsync(
                    $"SELECT count(*) FROM penny.household_audit WHERE expense_id = '{Id(museum)}' AND action = '{SharedRateFinalizer.Action}'"
                )
            ).ShouldBe(1);
        }
    }

    private static Dictionary<string, long> Shares(JsonElement expense) =>
        expense
            .GetProperty("splits")
            .EnumerateArray()
            .ToDictionary(
                split => split.GetProperty("userId").GetString()!,
                split => split.GetProperty("amountCents").GetInt64(),
                StringComparer.Ordinal
            );

    // Waits until the API's connection is blocked on a lock (fails after 10 s).
    private async Task WaitForLockWaitAsync()
    {
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (DateTime.UtcNow < deadline)
        {
            if (
                await CountAsync(
                    "SELECT count(*) FROM pg_stat_activity WHERE usename = 'penny_app' AND wait_event_type = 'Lock'"
                ) >= 1
            )
                return;
            await Task.Delay(25, Ct);
        }
        throw new TimeoutException("The finaliser never waited for the held lock.");
    }

    private static async Task ExecuteAsync(
        NpgsqlConnection connection,
        NpgsqlTransaction transaction,
        string sql
    )
    {
        await using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        await command.ExecuteNonQueryAsync(Ct);
    }
}
