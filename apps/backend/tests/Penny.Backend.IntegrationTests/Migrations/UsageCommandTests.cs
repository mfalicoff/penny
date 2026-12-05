using Penny.Backend.IntegrationTests.Infrastructure;
using Shouldly;
using Xunit;

namespace Penny.Backend.IntegrationTests.Migrations;

// The `usage` operator command (MAZ-147): the largest accounts by opaque id, never email.
public sealed class UsageCommandTests(ApiFixture fixture) : IntegrationTestBase(fixture)
{
    private Task<(int ExitCode, string Output, string Error)> RunAsync(
        string[] arguments,
        Dictionary<string, string>? extra = null
    )
    {
        var environment = new Dictionary<string, string>
        {
            ["ConnectionStrings__Postgres"] = Fixture.Connection,
        };
        foreach (var (key, value) in extra ?? [])
            environment[key] = value;
        return MaintenanceProcess.RunAsync(null, arguments, Ct, environment);
    }

    [Fact]
    public async Task whenAccountsUseResources_UsageCommand_ShouldListTheLargestById()
    {
        await RegisterAsync("heavy@example.test");
        await RegisterAsync("light@example.test");
        var month = new DateOnly(DateTime.UtcNow.Year, DateTime.UtcNow.Month, 1).ToString(
            "yyyy-MM-dd",
            System.Globalization.CultureInfo.InvariantCulture
        );
        await Fixture.SqlAsync(
            $"""
            INSERT INTO penny.account_usage (user_id, month, resource, amount)
            SELECT id, '{month}', 'ocr', CASE WHEN email = 'heavy@example.test' THEN 40 ELSE 2 END
            FROM penny.users;
            """,
            Ct
        );
        var heavy = (string)
            (await ScalarAsync("SELECT id FROM penny.users WHERE email = 'heavy@example.test'"))!;

        var report = await RunAsync(
            ["usage", "--top", "1"],
            new() { ["Quotas__OcrJobsPerMonth"] = "40" }
        );
        report.ExitCode.ShouldBe(0, report.Error);
        report.Output.ShouldContain($"ocr_jobs\t1\t{heavy}\t40");
        report.Output.ShouldNotContain("example.test");
        report.Error.ShouldContain("2 accounts");
        report.Error.ShouldContain("at quota: 0 storage, 1 OCR, 0 embeddings");

        var one = await RunAsync(["usage", "--user", heavy]);
        one.ExitCode.ShouldBe(0, one.Error);
        one.Output.ShouldContain("ocr_jobs\t40\t-");

        foreach (var arguments in new[] { new[] { "usage", "--top", "0" }, ["usage", "extra"] })
        {
            var invalid = await RunAsync(arguments);
            invalid.ExitCode.ShouldBe(1);
            invalid.Error.ShouldContain("Usage: usage");
        }
    }

    private async Task<object?> ScalarAsync(string sql)
    {
        await using var command = Fixture.App.CreateCommand(sql);
        return await command.ExecuteScalarAsync(Ct);
    }
}
