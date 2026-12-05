using System.Globalization;
using Penny.Backend.Api.Configuration;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Quotas;
using Penny.Backend.Persistence.Configuration;
using Penny.Backend.Persistence.Repositories;

namespace Penny.Backend.Api.Commands;

// `usage [--top N]` and `usage --user USER_ID` (MAZ-147): usage per account for the cost
// dashboard's follow-up. The dashboard shows the largest accounts' amounts by rank only;
// this command names them by account id (never email). Reads only, uses
// ConnectionStrings__Postgres and the Quotas__* settings, and never starts HTTP.
internal static class UsageCommand
{
    public const string Name = "usage";

    private const string Usage =
        "Usage: usage [--top N] | usage --user USER_ID. See docs/self-hosting/quotas.md.";

    public static async Task<int> RunAsync(string[] args, IConfiguration configuration)
    {
        var top = UsageService.TopAccounts;
        string? user = null;
        switch (args)
        {
            case [Name]:
                break;
            case [Name, "--top", var count]
                when int.TryParse(count, NumberStyles.None, CultureInfo.InvariantCulture, out top)
                    && top is >= 1 and <= 1000:
                break;
            case [Name, "--user", var id] when id.Length is > 0 and <= 64:
                user = id;
                break;
            default:
                Console.Error.WriteLine(Usage);
                return 1;
        }
        QuotaSettings quotas;
        DatabaseSettings settings;
        try
        {
            quotas = QuotaOptions.Read(configuration);
            settings = DatabaseSettings.Create(
                configuration.GetConnectionString("Postgres"),
                maxPoolSize: 1
            );
        }
        catch (InvalidOperationException error)
        {
            // Configuration errors name the setting and never include its value.
            Console.Error.WriteLine(error.Message);
            return 1;
        }
        using var stopping = new CancellationTokenSource();
        ConsoleCancelEventHandler cancel = (_, signal) =>
        {
            signal.Cancel = true;
            stopping.Cancel();
        };
        Console.CancelKeyPress += cancel;
        try
        {
            await using var database = settings.CreateDataSource();
            var service = new UsageService(
                new PostgresUsageRepository(database),
                quotas,
                TimeProvider.System
            );
            if (user is not null)
            {
                var view = await service.ReadAsync(user, stopping.Token);
                Console.WriteLine("resource\tused\tlimit");
                Print("receipt_storage_bytes", view.ReceiptStorage);
                Print("ocr_jobs", view.Ocr);
                Print("embeddings", view.Embeddings);
                return 0;
            }
            var report = await service.ReportAsync(top, stopping.Token);
            Console.WriteLine("resource\trank\taccount\tamount");
            Leaders("receipt_storage_bytes", report.TopReceiptStorage);
            Leaders("ocr_jobs", report.TopOcrJobs);
            Leaders("embeddings", report.TopEmbeddings);
            Console.Error.WriteLine(
                string.Create(
                    CultureInfo.InvariantCulture,
                    $"{report.Accounts} accounts; {report.ReceiptStorageBytes} receipt bytes, {report.OcrJobs} OCR jobs and {report.Embeddings} embeddings this month; at quota: {report.AtReceiptStorageQuota} storage, {report.AtOcrQuota} OCR, {report.AtEmbeddingsQuota} embeddings."
                )
            );
            return 0;
        }
        catch (Exception error)
            when (error
                    is Npgsql.NpgsqlException
                        or TimeoutException
                        or OperationCanceledException
                        or InvalidOperationException
            )
        {
            Console.Error.WriteLine(
                "Usage report failed. Check ConnectionStrings__Postgres, connectivity and that the database has been migrated. No credentials are logged."
            );
            return 1;
        }
        finally
        {
            Console.CancelKeyPress -= cancel;
        }
    }

    private static void Print(string resource, UsageMeasure measure) =>
        Console.WriteLine(
            string.Create(
                CultureInfo.InvariantCulture,
                $"{resource}\t{measure.Used}\t{(measure.Limit is { } limit ? limit.ToString(CultureInfo.InvariantCulture) : "-")}"
            )
        );

    private static void Leaders(string resource, IReadOnlyList<UsageLeader> leaders)
    {
        for (var index = 0; index < leaders.Count; index++)
            Console.WriteLine(
                string.Create(
                    CultureInfo.InvariantCulture,
                    $"{resource}\t{index + 1}\t{leaders[index].UserId}\t{leaders[index].Amount}"
                )
            );
    }
}
