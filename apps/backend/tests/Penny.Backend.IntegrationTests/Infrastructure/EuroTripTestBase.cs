using System.Net;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Penny.Backend.Application.Households;
using Penny.Backend.Persistence.Schema;
using Penny.Backend.Persistence.Schema.Entities;
using Shouldly;

namespace Penny.Backend.IntegrationTests.Infrastructure;

// The euro trip of the shared-currency suites (MAZ-151 phases 2 and 3): Alex (CAD ledger)
// creates it, Bea (USD ledger) joins, and a seeded cache of synthetic per-euro quotes
// stands in for the ECB. Expected amounts come from the TypeScript `crossRate`,
// `convertAmount` and `memberAmounts`.
public abstract class EuroTripTestBase(ApiFixture fixture) : SearchTestBase(fixture)
{
    protected static readonly DateOnly Friday = new(2026, 11, 6);
    protected static readonly DateOnly Monday = new(2026, 11, 9);
    protected static readonly DateOnly Tuesday = new(2026, 11, 10);

    protected SharedRateFinalizer Finalizer =>
        Fixture.Factory.Services.GetRequiredService<SharedRateFinalizer>();

    // Friday's and Monday's publications; Tuesday's when `tuesday` (USD 1.081, CAD 1.464).
    protected async Task SeedRatesAsync(bool tuesday = false)
    {
        var quotes = new List<(DateOnly, string, string)>
        {
            (Friday, "USD", "1.08"),
            (Friday, "CAD", "1.46"),
            (Monday, "USD", "1.0825"),
            (Monday, "CAD", "1.4655"),
        };
        if (tuesday)
            quotes.AddRange([(Tuesday, "USD", "1.081"), (Tuesday, "CAD", "1.464")]);
        await AddRatesAsync(quotes);
    }

    protected Task PublishTuesdayAsync() =>
        AddRatesAsync([(Tuesday, "USD", "1.081"), (Tuesday, "CAD", "1.464")]);

    private async Task AddRatesAsync(
        IEnumerable<(DateOnly Date, string Currency, string PerEuro)> quotes
    )
    {
        await using var context = PennyDbContext.Create(Fixture.Admin);
        foreach (var (date, currency, perEuro) in quotes)
            context.ExchangeRates.Add(
                new ExchangeRate
                {
                    RateDate = date,
                    Currency = currency,
                    PerEuro = perEuro,
                }
            );
        await context.SaveChangesAsync(Ct);
    }

    protected async Task<(
        string Alex,
        string AlexId,
        string Bea,
        string BeaId,
        string Trip
    )> EuroTripAsync()
    {
        var (alex, alexId) = await AccountAsync("alex@example.test");
        var (bea, beaId) = await AccountAsync("bea@example.test");
        var ledger = await GetLedgerAsync(bea);
        ledger["ledger"]!["currency"] = "USD";
        using (var saved = await PutLedgerAsync(bea, ledger))
            saved.StatusCode.ShouldBe(HttpStatusCode.OK);
        var trip = Id(
            (
                await ExpectAsync(
                    HttpMethod.Post,
                    "/api/households/trips",
                    alex,
                    HttpStatusCode.Created,
                    new
                    {
                        name = "Lisbon",
                        currency = "EUR",
                        startDate = "2026-10-28",
                        endDate = "2026-11-12",
                    }
                )
            ).GetProperty("household")
        );
        await AdmitAsync(trip, alex, bea);
        return (alex, alexId, bea, beaId, trip);
    }

    // 60.00 USD on Friday at the published 0.925926 EUR per USD.
    protected static Dictionary<string, object?> Dinner(string payerId) =>
        Expense(
            5556,
            payerId,
            "2026-11-06",
            new
            {
                title = "Dinner",
                originalAmount = 6000,
                originalCurrency = "USD",
                rate = "0.925926",
                rateStatus = "published",
                rateDate = "2026-11-06",
            }
        );

    // `amount` CAD cents on Tuesday, after Monday's publication: 0.682361 EUR per CAD,
    // provisionally (100.00 CAD is 68.24 EUR).
    protected static Dictionary<string, object?> Museum(
        string payerId,
        long amount = 10000,
        object? split = null
    )
    {
        var body = Expense(
            Convert(amount, "0.682361"),
            payerId,
            "2026-11-10",
            new
            {
                title = "Museum",
                originalAmount = amount,
                originalCurrency = "CAD",
                rate = "0.682361",
                rateStatus = "provisional",
                rateDate = "2026-11-09",
            }
        );
        if (split is not null)
            foreach (var property in JsonSerializer.SerializeToElement(split).EnumerateObject())
                body[property.Name] = property.Value;
        return body;
    }

    // Tuesday's published rate for CAD in euros: 1 / 1.464 to 6 significant digits.
    protected const string TuesdayRate = "0.68306";

    protected static long Convert(long cad, string rate) =>
        Penny.Backend.Domain.Ledgers.Currencies.ConvertAmount(cad, "CAD", rate, "EUR");

    protected static JsonElement Find(IEnumerable<JsonElement> rows, string title) =>
        rows.Single(row => row.GetProperty("title").GetString() == title);

    protected static void ShouldBeHome(
        JsonElement row,
        string currency,
        long total,
        long share,
        string? rate = null,
        string? status = null,
        string? rateDate = null
    )
    {
        var home = row.GetProperty("home");
        home.GetProperty("currency").GetString().ShouldBe(currency);
        home.GetProperty("totalCents").GetInt64().ShouldBe(total);
        home.GetProperty("shareCents").GetInt64().ShouldBe(share);
        (home.TryGetProperty("rate", out var r) ? r.GetString() : null).ShouldBe(rate);
        (home.TryGetProperty("rateStatus", out var s) ? s.GetString() : null).ShouldBe(status);
        (home.TryGetProperty("rateDate", out var d) ? d.GetString() : null).ShouldBe(rateDate);
    }
}
