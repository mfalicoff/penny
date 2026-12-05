using System.Net;
using System.Net.Http.Json;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.DependencyInjection.Extensions;
using Penny.Backend.Api.Authentication;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Authentication;
using Penny.Backend.Application.RateLimits;
using Penny.Backend.Domain.Errors;
using Penny.Backend.IntegrationTests.Controllers;
using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Http;

// MAZ-147: rate limits and sign-up limits count in PostgreSQL, so they hold across API
// processes. Each test starts its own hosts on the shared test database, as separate
// API containers behind one load balancer would.
public sealed class SharedRateLimitTests(ApiFixture fixture) : IntegrationTestBase(fixture)
{
    private const string Password = "a secure test password";

    // Every host in a test shares one frozen instant, so a test's requests all fall in the
    // same epoch-aligned window, however long they take.
    private readonly DateTimeOffset now = DateTimeOffset.UtcNow;

    private TestApiFactory Host(params (string Key, string Value)[] settings)
    {
        var host = new TestApiFactory(
            Fixture.Connection,
            settings.ToDictionary(setting => setting.Key, s => s.Value)
        );
        host.Clock.Set(now);
        return host;
    }

    private static async Task<HttpResponseMessage> RegisterWithAsync(
        HttpClient client,
        string email
    ) => await client.PostAsJsonAsync("/api/auth/register", new { email, password = Password }, Ct);

    private static async Task ShouldBeLimitedAsync(
        HttpResponseMessage response,
        string code,
        string message,
        int maxRetryAfter
    )
    {
        var text = await response.Content.ReadAsStringAsync(Ct);
        response.StatusCode.ShouldBe((HttpStatusCode)429, text);
        var root = JsonDocument.Parse(text).RootElement;
        root.GetProperty("code").GetString().ShouldBe(code);
        root.GetProperty("error").GetString().ShouldBe(message);
        int.Parse(
                response.Headers.GetValues("Retry-After").Single(),
                System.Globalization.CultureInfo.InvariantCulture
            )
            .ShouldBeInRange(1, maxRetryAfter);
    }

    [Fact]
    public async Task whenSameWindowHitConcurrently_RateLimitStore_ShouldCountEveryRequestOnce()
    {
        var store = Fixture.Factory.Services.GetRequiredService<IRateLimitStore>();
        var start = SharedWindow.Start(Fixture.Factory.Clock.GetUtcNow(), TimeSpan.FromMinutes(1));
        var hash = SharedWindow.PartitionHash("auth", "198.51.100.7");
        var counts = await Task.WhenAll(
            Enumerable
                .Range(0, 20)
                .Select(_ => store.HitAsync("auth", hash, start, start.AddMinutes(1), Ct))
        );
        counts.Order().ShouldBe(Enumerable.Range(1, 20).Select(count => (long)count));
        (await store.PurgeAsync(start.AddMinutes(1), Ct)).ShouldBe(1);
        (await store.HitAsync("auth", hash, start, start.AddMinutes(1), Ct)).ShouldBe(1);
        // Neither the address nor the policy key is stored, only their hash.
        (
            (long)
                (
                    await ScalarAsync(
                        "SELECT count(*) FROM penny.rate_limit_windows WHERE partition_hash LIKE '%198%'"
                    )
                )!
        ).ShouldBe(0);
    }

    [Fact]
    public async Task whenAttemptsSpreadOverTwoHosts_SignInRateLimit_ShouldHoldAcrossBoth()
    {
        await using var first = Host(("Auth:RateLimitPermits", "6"));
        await using var second = Host(("Auth:RateLimitPermits", "6"));
        using var one = CreateClient(first);
        using var two = CreateClient(second);
        for (var attempt = 0; attempt < 6; attempt++)
        {
            using var login = await (attempt % 2 == 0 ? one : two).PostAsJsonAsync(
                "/api/auth/login",
                new { },
                Ct
            );
            login.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        }
        foreach (var client in new[] { one, two })
        {
            using var limited = await client.PostAsJsonAsync("/api/auth/login", new { }, Ct);
            await ShouldBeLimitedAsync(
                limited,
                ErrorCodes.RateLimitAuth,
                AuthRateLimit.Message,
                (int)AuthRateLimit.Window.TotalSeconds
            );
        }
    }

    [Fact]
    public async Task whenSearchesSpreadOverTwoHosts_SearchRateLimit_ShouldHoldPerSession()
    {
        await using var first = Host(("Search:RateLimitPermits", "3"));
        await using var second = Host(("Search:RateLimitPermits", "3"));
        using var one = CreateClient(first);
        using var two = CreateClient(second);
        var token = await RegisterAsync("searcher@example.test");
        var other = await RegisterAsync("other-searcher@example.test");
        HttpRequestMessage Search(string bearer)
        {
            var request = Authorized(HttpMethod.Post, "/api/v1/search/transactions", bearer);
            request.Content = JsonContent.Create(new { query = "coffee" });
            return request;
        }
        for (var attempt = 0; attempt < 3; attempt++)
        {
            using var found = await (attempt % 2 == 0 ? one : two).SendAsync(Search(token), Ct);
            found.StatusCode.ShouldBe(HttpStatusCode.OK);
        }
        using (var limited = await one.SendAsync(Search(token), Ct))
            limited.StatusCode.ShouldBe((HttpStatusCode)429);
        using var others = await two.SendAsync(Search(other), Ct);
        others.StatusCode.ShouldBe(HttpStatusCode.OK);
    }

    [Fact]
    public async Task whenStoreUnavailable_RateLimit_ShouldLetRequestsThrough()
    {
        await using var factory = new TestApiFactory(
            Fixture.Connection,
            new Dictionary<string, string> { ["Auth:RateLimitPermits"] = "1" },
            services =>
            {
                services.RemoveAll<IRateLimitStore>();
                services.AddSingleton<IRateLimitStore, UnavailableStore>();
            }
        );
        using var client = CreateClient(factory);
        for (var attempt = 0; attempt < 3; attempt++)
        {
            using var login = await client.PostAsJsonAsync("/api/auth/login", new { }, Ct);
            login.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
        }
    }

    [Fact]
    public async Task whenClientRegistersTooOften_Registration_ShouldBeLimitedAcrossHosts()
    {
        await using var first = Host(("Auth:RegistrationsPerClientPerDay", "2"));
        await using var second = Host(("Auth:RegistrationsPerClientPerDay", "2"));
        using var one = CreateClient(first);
        using var two = CreateClient(second);
        // Invalid sign-ups and taken emails don't use the allowance up.
        using (var invalid = await RegisterWithAsync(one, "not an email"))
            invalid.StatusCode.ShouldBe(HttpStatusCode.BadRequest);
        using (var created = await RegisterWithAsync(one, "first@example.test"))
            created.StatusCode.ShouldBe(HttpStatusCode.Created);
        using (var taken = await RegisterWithAsync(two, "first@example.test"))
            taken.StatusCode.ShouldBe(HttpStatusCode.Conflict);
        using (var created = await RegisterWithAsync(two, "second@example.test"))
            created.StatusCode.ShouldBe(HttpStatusCode.Created);
        using (var limited = await RegisterWithAsync(one, "third@example.test"))
            await ShouldBeLimitedAsync(
                limited,
                ErrorCodes.RateLimitRegistration,
                SignUpLimiter.TooManyFromClient,
                86_400
            );
        (
            (long)
                (
                    await ScalarAsync(
                        "SELECT count(*) FROM penny.users WHERE email = 'third@example.test'"
                    )
                )!
        ).ShouldBe(0);
        // Signing in is not a sign-up.
        using var login = await one.PostAsJsonAsync(
            "/api/auth/login",
            new { email = "first@example.test", password = Password },
            Ct
        );
        login.StatusCode.ShouldBe(HttpStatusCode.OK);
    }

    [Fact]
    public async Task whenServerReachesDailyAccountCap_Registration_ShouldPauseUntilTomorrow()
    {
        await using var first = Host(("Auth:NewAccountsPerDay", "1"));
        await using var second = Host(("Auth:NewAccountsPerDay", "1"));
        var noon = new DateTimeOffset(2026, 6, 1, 12, 0, 0, TimeSpan.Zero);
        first.Clock.Set(noon);
        second.Clock.Set(noon);
        using var one = CreateClient(first);
        using var two = CreateClient(second);
        using (var created = await RegisterWithAsync(one, "early@example.test"))
            created.StatusCode.ShouldBe(HttpStatusCode.Created);
        using (var paused = await RegisterWithAsync(two, "late@example.test"))
            await ShouldBeLimitedAsync(
                paused,
                ErrorCodes.RateLimitNewAccounts,
                SignUpLimiter.Paused,
                12 * 3600
            );
        second.Clock.Set(noon.AddDays(1));
        using var tomorrow = await RegisterWithAsync(two, "late@example.test");
        tomorrow.StatusCode.ShouldBe(HttpStatusCode.Created);
    }

    private async Task<object?> ScalarAsync(string sql)
    {
        await using var command = Fixture.App.CreateCommand(sql);
        return await command.ExecuteScalarAsync(Ct);
    }

    private sealed class UnavailableStore : IRateLimitStore
    {
        public Task<long> HitAsync(
            string policy,
            string partitionHash,
            DateTimeOffset windowStart,
            DateTimeOffset expiresAt,
            CancellationToken cancellationToken
        ) => throw new Npgsql.NpgsqlException("Synthetic outage.");

        public Task<int> PurgeAsync(DateTimeOffset now, CancellationToken cancellationToken) =>
            Task.FromResult(0);
    }
}
