using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Penny.Backend.IntegrationTests.Infrastructure;
using Penny.Backend.Persistence.Migrations;
using Penny.Backend.Persistence.Schema;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Migrations;

// Migration AddCapturedPurchaseSources (MAZ-297) on real rows: a purchase captured before
// contract 2.9.0 becomes an item with one Apple Pay source that keeps its idempotency key.
// The database is taken back to the migration before it (a fixture device, see
// PopulatedUpgradeTests), given such a row, and upgraded the way a release does it. All
// data is synthetic.
public sealed class AddCapturedPurchaseSourcesTests(ApiFixture fixture) : HouseholdTestBase(fixture)
{
    private static readonly string LegacyId = new('a', 32);

    [Fact]
    public async Task whenPurchasesCapturedBeforeSources_Migrate_ShouldGiveEachOneApplePaySource()
    {
        At(Noon);
        var (token, userId) = await AccountAsync("legacy-capture@example.test");
        await using (var context = PennyDbContext.Create(Fixture.Admin))
        {
            var migrations = context.Database.GetMigrations().ToList();
            // Later migrations are rolled back too and reapplied by the upgrade below.
            var sources = migrations.FindIndex(migration =>
                migration.EndsWith("_AddCapturedPurchaseSources", StringComparison.Ordinal)
            );
            sources.ShouldBeGreaterThan(0);
            await context.GetService<IMigrator>().MigrateAsync(migrations[sources - 1], Ct);
        }
        var at = Noon.AddMinutes(-5);
        await Fixture.SqlAsync(
            $"""
            INSERT INTO penny.captured_purchases (id, user_id, idempotency_key, merchant, amount, currency, card, captured_at, created_at, status)
            VALUES ('{LegacyId}', '{userId}', 'legacy-tap', 'Sample Cafe', 1234, 'CAD', 'Sample Card',
                    TIMESTAMPTZ '{at:yyyy-MM-dd HH:mm:ss}+00', TIMESTAMPTZ '{at:yyyy-MM-dd HH:mm:ss}+00', 'to_review');
            """,
            Ct
        );

        await DatabaseMigrator.ApplyAsync(Fixture.App, Ct);

        using var request = Authorized(HttpMethod.Get, "/api/purchase-inbox", bearer: token);
        using var response = await Client.SendAsync(request, Ct);
        response.StatusCode.ShouldBe(HttpStatusCode.OK);
        var item = (await response.Content.ReadFromJsonAsync<JsonElement>(Ct))
            .GetProperty("items")
            .EnumerateArray()
            .Single();
        var source = item.GetProperty("sources").EnumerateArray().Single();
        source.GetProperty("idempotencyKey").GetString().ShouldBe("legacy-tap");
        source.GetProperty("source").GetString().ShouldBe("apple_pay");
        source.GetProperty("sourceApp").ValueKind.ShouldBe(JsonValueKind.Null);
        source.GetProperty("merchant").GetString().ShouldBe("Sample Cafe");
        source.GetProperty("card").GetString().ShouldBe("Sample Card");
        source.GetProperty("capturedAt").GetInt64().ShouldBe(Millis(at));

        // A retried upload of the old tap still finds its item.
        using var retry = Authorized(HttpMethod.Post, "/api/purchase-inbox", bearer: token);
        retry.Content = JsonContent.Create(
            new
            {
                idempotencyKey = "legacy-tap",
                merchant = "Sample Cafe",
                amount = 1234,
                currency = "CAD",
                capturedAt = Millis(at),
            }
        );
        using var again = await Client.SendAsync(retry, Ct);
        again.StatusCode.ShouldBe(HttpStatusCode.OK);
        (await again.Content.ReadFromJsonAsync<JsonElement>(Ct))
            .GetProperty("id")
            .GetString()
            .ShouldBe(LegacyId);
    }
}
