using System.Net;
using System.Text;
using System.Text.Json;
using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Controllers;

// Contract 2.7.0 (MAZ-151 phase 3) over real HTTP and PostgreSQL: shared search results
// carry the viewer's home amounts like the projection's rows, and the entries CSV lists
// what a shared expense was paid in. All data is synthetic.
public sealed class SharedCurrencyReadTests(ApiFixture fixture) : EuroTripTestBase(fixture)
{
    private static List<JsonElement> Rows(JsonElement page) =>
        [.. page.GetProperty("items").EnumerateArray().Select(item => item.GetProperty("entry"))];

    [Fact]
    public async Task whenSharedExpenseIsInAnotherCurrency_Search_ShouldShowEachViewerTheirHomeAmounts()
    {
        await SeedRatesAsync();
        var (alex, alexId, bea, beaId, trip) = await EuroTripAsync();
        await CreateExpenseAsync(trip, alex, Dinner(alexId));
        await CreateExpenseAsync(trip, bea, Museum(beaId));

        var alexRows = Rows(await SearchAsync(alex, new { query = "", source = "shared" }));
        alexRows.Count.ShouldBe(2);
        var dinner = Find(alexRows, "Dinner");
        dinner.GetProperty("householdCurrency").GetString().ShouldBe("EUR");
        dinner.GetProperty("totalCents").GetInt64().ShouldBe(5556);
        dinner.GetProperty("originalCurrency").GetString().ShouldBe("USD");
        // The same amounts the projection shows (SharedCurrencyTests).
        ShouldBeHome(dinner, "CAD", 8111, 4056, "1.35185", "published", "2026-11-06");
        ShouldBeHome(Find(alexRows, "Museum"), "CAD", 10000, 5000);
        var beaRows = Rows(await SearchAsync(bea, new { query = "", source = "shared" }));
        ShouldBeHome(Find(beaRows, "Dinner"), "USD", 6000, 3000);
        ShouldBeHome(
            Find(beaRows, "Museum"),
            "USD",
            7387,
            3694,
            "0.738656",
            "provisional",
            "2026-11-09"
        );
        var projected = (await ProjectionAsync(bea, "?month=2026-11"))
            .GetProperty("transactions")
            .EnumerateArray()
            .ToList();
        Find(beaRows, "Museum")
            .GetProperty("home")
            .GetRawText()
            .ShouldBe(Find(projected, "Museum").GetProperty("home").GetRawText());
    }

    [Fact]
    public async Task whenHouseholdUsesTheViewersCurrency_Search_ShouldOmitHome()
    {
        var (alex, alexId) = await AccountAsync("alex@example.test");
        At(Noon);
        var home = Id(await CreateHouseholdAsync(alex));
        await CreateExpenseAsync(home, alex, Expense(1000, alexId));
        var row = Rows(await SearchAsync(alex, new { query = "", source = "shared" })).Single();
        row.TryGetProperty("home", out _).ShouldBeFalse();
    }

    [Fact]
    public async Task whenSharedExpensePaidInAnotherCurrency_ExportEntries_ShouldListWhatWasPaid()
    {
        await SeedRatesAsync();
        var (alex, alexId, bea, beaId, trip) = await EuroTripAsync();
        await CreateExpenseAsync(trip, alex, Dinner(alexId));
        await CreateExpenseAsync(trip, bea, Museum(beaId));
        await CreateExpenseAsync(trip, alex, Expense(1200, alexId, "2026-11-07"));

        using var response = await SendAsync(HttpMethod.Get, "/api/export/entries", bea);
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        var text = Encoding.UTF8.GetString(await response.Content.ReadAsByteArrayAsync(Ct));
        text.ShouldContain(
            "2026-11-06,Expense,Dinner,Groceries,,55.56,27.78,EUR,Lisbon,,,60.00,USD,0.925926\r\n"
        );
        text.ShouldContain(
            "2026-11-10,Expense,Museum,Groceries,,68.24,34.12,EUR,Lisbon,,,100.00,CAD,0.682361\r\n"
        );
        // Paid in the trip's own currency: nothing more to say.
        text.ShouldContain(
            "2026-11-07,Expense,Groceries,Groceries,,12.00,6.00,EUR,Lisbon,,,,,\r\n"
        );
    }

    [Fact]
    public async Task whenHouseholdHasNoMinorUnits_ExportEntries_ShouldWriteWholeYen()
    {
        var (alex, alexId) = await AccountAsync("alex@example.test");
        At(Noon);
        var created = await ExpectAsync(
            HttpMethod.Post,
            "/api/households",
            alex,
            HttpStatusCode.Created,
            new { name = "Tokyo flat", currency = "JPY" }
        );
        var home = Id(created.GetProperty("household"));
        await CreateExpenseAsync(home, alex, Expense(13700, alexId));

        using var response = await SendAsync(HttpMethod.Get, "/api/export/entries", alex);
        var text = Encoding.UTF8.GetString(await response.Content.ReadAsByteArrayAsync(Ct));
        text.ShouldContain(
            "2026-09-28,Expense,Groceries,Groceries,,13700,13700,JPY,Tokyo flat,,,,,\r\n"
        );
    }
}
