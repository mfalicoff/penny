using System.Globalization;
using System.Net;
using System.Text.Json;
using Microsoft.Extensions.DependencyInjection;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Abstractions.Search;
using Penny.Backend.Application.Authentication;
using Penny.Backend.Application.Receipts;
using Penny.Backend.Application.Search;
using Penny.Backend.Domain.Errors;
using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Controllers;

// MAZ-147: per-account quotas and usage against real PostgreSQL. Hosts with quotas share
// the test database and receipt store with the shared host, as API replicas would.
public sealed class QuotaTests(ApiFixture fixture) : ReceiptTextTestBase(fixture)
{
    private const int Megabyte = 1024 * 1024;
    private static readonly DateTimeOffset March = new(2026, 3, 15, 12, 0, 0, TimeSpan.Zero);
    private static readonly DateTimeOffset April = new(2026, 4, 1, 0, 0, 0, TimeSpan.Zero);

    private TestApiFactory QuotaHost(params (string Key, string Value)[] settings)
    {
        var values = new Dictionary<string, string>
        {
            ["Receipts:Root"] = Fixture.ReceiptRoot,
            ["Receipts:MasterKey"] = Fixture.ReceiptKey,
            ["Backend:MaxRequestBodyBytes"] = (2 * Megabyte).ToString(CultureInfo.InvariantCulture),
        };
        foreach (var (key, value) in settings)
            values[key] = value;
        return new TestApiFactory(Fixture.Connection, values);
    }

    private static async Task<HttpResponseMessage> UploadWithAsync(
        HttpClient client,
        string token,
        byte[] content
    )
    {
        using var request = Authorized(HttpMethod.Post, "/api/receipts", bearer: token);
        request.Content = new ByteArrayContent(content);
        request.Content.Headers.ContentType = new("application/pdf");
        request.Content.Headers.TryAddWithoutValidation(
            "Content-Disposition",
            Disposition("receipt.pdf")
        );
        return await client.SendAsync(request, Ct);
    }

    private static byte[] Pdf(int length)
    {
        var bytes = new byte[length];
        "%PDF-1.7\n"u8.CopyTo(bytes);
        return bytes;
    }

    private static async Task<JsonElement> UsageAsync(HttpClient client, string token)
    {
        using var response = await client.SendAsync(
            Authorized(HttpMethod.Get, "/api/usage", bearer: token),
            Ct
        );
        var text = await response.Content.ReadAsStringAsync(Ct);
        response.StatusCode.ShouldBe(HttpStatusCode.OK, text);
        return JsonDocument.Parse(text).RootElement.Clone();
    }

    private static async Task ShouldBeErrorAsync(
        HttpResponseMessage response,
        HttpStatusCode status,
        string code,
        string message
    )
    {
        var text = await response.Content.ReadAsStringAsync(Ct);
        response.StatusCode.ShouldBe(status, text);
        var root = JsonDocument.Parse(text).RootElement;
        root.GetProperty("code").GetString().ShouldBe(code);
        root.GetProperty("error").GetString().ShouldBe(message);
    }

    private List<string> StoredFiles() =>
        Directory.Exists(Fixture.ReceiptRoot)
            ? [.. Directory.EnumerateFiles(Fixture.ReceiptRoot, "*", SearchOption.AllDirectories)]
            : [];

    private async Task<string> TextStatusAsync(string receiptId) =>
        (string)
            (
                await ScalarAsync(
                    $"SELECT status FROM penny.receipt_texts WHERE receipt_id = '{receiptId}'"
                )
            )!;

    private async Task<long> MeteredAsync(string userId, string month, string resource) =>
        (long)
            (
                await ScalarAsync(
                    $"SELECT COALESCE(SUM(amount), 0)::bigint FROM penny.account_usage WHERE user_id = '{userId}' AND month = '{month}' AND resource = '{resource}'"
                )
            )!;

    [Fact]
    public async Task whenNoQuotaConfigured_Usage_ShouldReportUsageWithoutLimits()
    {
        Fixture.Factory.Clock.Set(March);
        var (token, _) = await AccountAsync("usage@example.test");
        var empty = await UsageAsync(Client, token);
        empty.GetProperty("receiptStorageBytes").GetProperty("used").GetInt64().ShouldBe(0);
        empty
            .GetProperty("receiptStorageBytes")
            .GetProperty("limit")
            .ValueKind.ShouldBe(JsonValueKind.Null);
        empty.GetProperty("ocrJobs").GetProperty("limit").ValueKind.ShouldBe(JsonValueKind.Null);
        empty.GetProperty("embeddings").GetProperty("used").GetInt64().ShouldBe(0);
        empty.GetProperty("resetsAt").GetDateTimeOffset().ShouldBe(April);
        await UploadReceiptAsync(token, "receipt.pdf", "application/pdf", Pdf(4096));
        (await UsageAsync(Client, token))
            .GetProperty("receiptStorageBytes")
            .GetProperty("used")
            .GetInt64()
            .ShouldBe(4096);
        using var anonymous = await Client.GetAsync("/api/usage", Ct);
        anonymous.StatusCode.ShouldBe(HttpStatusCode.Unauthorized);
    }

    [Fact]
    public async Task whenUploadWouldExceedStorageQuota_ReceiptUpload_ShouldRefuseAndStoreNothing()
    {
        await using var host = QuotaHost(("Quotas:ReceiptStorageMegabytes", "1"));
        using var client = CreateClient(host);
        var (token, userId) = await AccountAsync("storage@example.test");
        using (var first = await UploadWithAsync(client, token, Pdf(600_000)))
            first.StatusCode.ShouldBe(HttpStatusCode.Created);
        var files = StoredFiles().Count;
        using (var refused = await UploadWithAsync(client, token, Pdf(600_000)))
            await ShouldBeErrorAsync(
                refused,
                HttpStatusCode.Forbidden,
                ErrorCodes.QuotaReceiptStorage,
                ReceiptService.StorageFull
            );
        StoredFiles().Count.ShouldBe(files);
        (
            (long)
                (
                    await ScalarAsync(
                        $"SELECT count(*) FROM penny.receipts WHERE user_id = '{userId}'"
                    )
                )!
        ).ShouldBe(1);
        // What still fits is stored; another account has its own quota.
        using (var small = await UploadWithAsync(client, token, Pdf(400_000)))
            small.StatusCode.ShouldBe(HttpStatusCode.Created);
        var (other, _) = await AccountAsync("other-storage@example.test");
        using (var others = await UploadWithAsync(client, other, Pdf(600_000)))
            others.StatusCode.ShouldBe(HttpStatusCode.Created);
        var usage = await UsageAsync(client, token);
        usage.GetProperty("receiptStorageBytes").GetProperty("used").GetInt64().ShouldBe(1_000_000);
        usage.GetProperty("receiptStorageBytes").GetProperty("limit").GetInt64().ShouldBe(Megabyte);
    }

    [Fact]
    public async Task whenUploadsRaceAtStorageQuota_ReceiptUpload_ShouldStoreOnlyWhatFits()
    {
        await using var host = QuotaHost(("Quotas:ReceiptStorageMegabytes", "1"));
        using var client = CreateClient(host);
        var (token, userId) = await AccountAsync("race@example.test");
        var responses = await Task.WhenAll(
            Enumerable.Range(0, 6).Select(_ => UploadWithAsync(client, token, Pdf(400_000)))
        );
        responses.Count(response => response.StatusCode == HttpStatusCode.Created).ShouldBe(2);
        responses.Count(response => response.StatusCode == HttpStatusCode.Forbidden).ShouldBe(4);
        foreach (var response in responses)
            response.Dispose();
        (
            (long)
                (
                    await ScalarAsync(
                        $"SELECT sum(size_bytes)::bigint FROM penny.receipts WHERE user_id = '{userId}'"
                    )
                )!
        ).ShouldBe(800_000);
    }

    [Fact]
    public async Task whenOcrQuotaReached_ReceiptText_ShouldWaitForNextMonth()
    {
        await using var host = QuotaHost(("Quotas:OcrJobsPerMonth", "1"));
        using var client = CreateClient(host);
        host.Clock.Set(March);
        var (token, userId) = await AccountAsync("ocr@example.test");
        var (otherToken, otherId) = await AccountAsync("ocr-other@example.test");
        string first;
        using (var response = await UploadWithAsync(client, token, Pdf(2048)))
            first = JsonDocument
                .Parse(await response.Content.ReadAsStringAsync(Ct))
                .RootElement.GetProperty("id")
                .GetString()!;
        string second;
        using (var response = await UploadWithAsync(client, token, Pdf(2048)))
            second = JsonDocument
                .Parse(await response.Content.ReadAsStringAsync(Ct))
                .RootElement.GetProperty("id")
                .GetString()!;
        string others;
        using (var response = await UploadWithAsync(client, otherToken, Pdf(2048)))
            others = JsonDocument
                .Parse(await response.Content.ReadAsStringAsync(Ct))
                .RootElement.GetProperty("id")
                .GetString()!;
        var services = host.Services;
        var texts = new ReceiptTextService(
            services.GetRequiredService<IReceiptTextRepository>(),
            new FixedTextExtractor("SYNTHETIC GROCER TOTAL 12.00"),
            services.GetRequiredService<ITextEmbedder>(),
            ReceiptTextSettings.Default with
            {
                Concurrency = 1,
            },
            host.Clock
        );
        // One job each this month: the account's second receipt waits, the other
        // account's is read.
        (await texts.CatchUpAsync(Ct)).ShouldBe(2);
        var statuses = new[] { await TextStatusAsync(first), await TextStatusAsync(second) };
        statuses.Count(status => status == ReceiptTextStatus.Done).ShouldBe(1);
        statuses.Count(status => status == ReceiptTextStatus.Pending).ShouldBe(1);
        (await TextStatusAsync(others)).ShouldBe(ReceiptTextStatus.Done);
        (await MeteredAsync(userId, "2026-03-01", "ocr")).ShouldBe(1);
        (await MeteredAsync(otherId, "2026-03-01", "ocr")).ShouldBe(1);
        (await UsageAsync(client, token))
            .GetProperty("ocrJobs")
            .GetProperty("used")
            .GetInt64()
            .ShouldBe(1);
        host.Clock.Set(April);
        (await texts.CatchUpAsync(Ct)).ShouldBe(1);
        (await TextStatusAsync(first)).ShouldBe(ReceiptTextStatus.Done);
        (await TextStatusAsync(second)).ShouldBe(ReceiptTextStatus.Done);
        (await MeteredAsync(userId, "2026-04-01", "ocr")).ShouldBe(1);
    }

    [Fact]
    public async Task whenEmbeddingQuotaReached_EmbeddingOutbox_ShouldWaitForNextMonth()
    {
        await using var host = QuotaHost(("Quotas:EmbeddingsPerMonth", "5"));
        using var client = CreateClient(host);
        host.Clock.Set(March);
        Fixture.Factory.Clock.Set(March);
        var (token, userId) = await AccountAsync("embed@example.test");
        var (otherToken, otherId) = await AccountAsync("embed-other@example.test");
        await SeedLedgerAsync(token);
        await SeedLedgerAsync(otherToken);
        var owed = (long)
            (
                await ScalarAsync(
                    $"SELECT count(*) FROM penny.search_documents WHERE user_id = '{userId}' AND embedding_due_at IS NOT NULL"
                )
            )!;
        owed.ShouldBeGreaterThan(0);
        // The account already used its month.
        await Fixture.SqlAsync(
            $"INSERT INTO penny.account_usage (user_id, month, resource, amount) VALUES ('{userId}', '2026-03-01', 'embeddings', 5)",
            Ct
        );
        var embeddings = host.Services.GetRequiredService<SearchEmbeddingService>();
        (await embeddings.CatchUpAsync(Ct)).ShouldBe(owed);
        (
            (long)
                (
                    await ScalarAsync(
                        $"SELECT count(*) FROM penny.search_documents WHERE user_id = '{userId}' AND embedding_due_at IS NOT NULL"
                    )
                )!
        ).ShouldBe(owed);
        (await MeteredAsync(otherId, "2026-03-01", "embeddings")).ShouldBe(owed);
        (await MeteredAsync(userId, "2026-03-01", "embeddings")).ShouldBe(5);
        var usage = await UsageAsync(client, token);
        usage.GetProperty("embeddings").GetProperty("used").GetInt64().ShouldBe(5);
        usage.GetProperty("embeddings").GetProperty("limit").GetInt64().ShouldBe(5);
        // A new month: the waiting passages are embedded and counted there.
        host.Clock.Set(April);
        (await embeddings.CatchUpAsync(Ct)).ShouldBe(owed);
        (
            (long)
                (
                    await ScalarAsync(
                        $"SELECT count(*) FROM penny.search_documents WHERE user_id = '{userId}' AND embedding_due_at IS NOT NULL"
                    )
                )!
        ).ShouldBe(0);
        (await MeteredAsync(userId, "2026-04-01", "embeddings")).ShouldBe(owed);
    }

    [Fact]
    public async Task whenVerifiedEmailRequired_ReceiptUpload_ShouldWaitForVerification()
    {
        // Email on (an unreachable SMTP server is enough: the worker is off) and required.
        await using var host = QuotaHost(
            ("Email:Smtp:Host", "127.0.0.1"),
            ("Email:Smtp:Port", "1"),
            ("Email:Smtp:Security", "none"),
            ("Email:From", "penny@example.test"),
            ("Email:AppUrl", "http://localhost:4173"),
            ("Email:Worker", "false"),
            ("Auth:RequireVerifiedEmail", "true")
        );
        using var client = CreateClient(host);
        var token = await RegisterAsync("unverified@example.test", client);
        using (var refused = await UploadWithAsync(client, token, Pdf(2048)))
            await ShouldBeErrorAsync(
                refused,
                HttpStatusCode.Forbidden,
                ErrorCodes.AuthEmailUnverified,
                VerifiedEmailRequirement.Message
            );
        StoredFiles().ShouldBeEmpty();
        await Fixture.SqlAsync(
            "UPDATE penny.users SET email_verified_at = now() WHERE email = 'unverified@example.test'",
            Ct
        );
        using (var accepted = await UploadWithAsync(client, token, Pdf(2048)))
            accepted.StatusCode.ShouldBe(HttpStatusCode.Created);
    }

    [Fact]
    public async Task whenVerifiedEmailRequiredWithoutEmail_ReceiptUpload_ShouldNotWait()
    {
        // Nobody can verify while the server sends no email, so nothing waits for it.
        await using var host = QuotaHost(("Auth:RequireVerifiedEmail", "true"));
        using var client = CreateClient(host);
        var token = await RegisterAsync("no-email@example.test", client);
        (
            await ScalarAsync(
                "SELECT email_verified_at FROM penny.users WHERE email = 'no-email@example.test'"
            )
        ).ShouldBe(DBNull.Value);
        using var accepted = await UploadWithAsync(client, token, Pdf(2048));
        accepted.StatusCode.ShouldBe(HttpStatusCode.Created);
    }

    [Fact]
    public async Task whenAccountDeleted_Usage_ShouldBeRemoved()
    {
        Fixture.Factory.Clock.Set(March);
        var (token, userId) = await AccountAsync("deleted-usage@example.test");
        await Fixture.SqlAsync(
            $"INSERT INTO penny.account_usage (user_id, month, resource, amount) VALUES ('{userId}', '2026-03-01', 'ocr', 3)",
            Ct
        );
        var usage = Fixture.Factory.Services.GetRequiredService<IUsageRepository>();
        (await usage.ReadAsync(userId, new DateOnly(2026, 3, 1), Ct)).OcrJobs.ShouldBe(3);
        using var deleted = await SendAsync(
            HttpMethod.Post,
            "/api/account/delete",
            token,
            new { password = TestPassword }
        );
        deleted.StatusCode.ShouldBe(HttpStatusCode.OK, await deleted.Content.ReadAsStringAsync(Ct));
        (
            (long)
                (
                    await ScalarAsync(
                        $"SELECT count(*) FROM penny.account_usage WHERE user_id = '{userId}'"
                    )
                )!
        ).ShouldBe(0);
    }
}
