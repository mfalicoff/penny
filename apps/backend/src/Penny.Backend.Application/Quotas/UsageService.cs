using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Diagnostics;

namespace Penny.Backend.Application.Quotas;

// The signed-in account's usage against its quotas (MAZ-147, GET /api/usage), and the
// server-wide snapshot behind the usage gauges and the `usage` command.
public sealed class UsageService(IUsageRepository usage, QuotaSettings quotas, TimeProvider clock)
{
    public const int TopAccounts = 10;

    public QuotaSettings Quotas => quotas;

    public async Task<AccountUsageView> ReadAsync(
        string userId,
        CancellationToken cancellationToken
    )
    {
        var now = clock.GetUtcNow();
        var month = QuotaSettings.MonthOf(now);
        var used = await usage.ReadAsync(userId, month, cancellationToken);
        var next = month.AddMonths(1);
        return new(
            new UsageMeasure(used.ReceiptStorageBytes, quotas.ReceiptStorageBytes),
            new UsageMeasure(used.OcrJobs, quotas.OcrJobsPerMonth),
            new UsageMeasure(used.Embeddings, quotas.EmbeddingsPerMonth),
            new DateTimeOffset(next.Year, next.Month, 1, 0, 0, 0, TimeSpan.Zero)
        );
    }

    public Task<UsageReport> ReportAsync(int top, CancellationToken cancellationToken) =>
        usage.ReportAsync(QuotaSettings.MonthOf(clock.GetUtcNow()), top, quotas, cancellationToken);

    public async Task<UsageMetrics> RefreshMetricsAsync(CancellationToken cancellationToken)
    {
        var report = await ReportAsync(TopAccounts, cancellationToken);
        var metrics = new UsageMetrics(
            report.Accounts,
            new Dictionary<string, long>(StringComparer.Ordinal)
            {
                [UsageResource.ReceiptStorage] = report.ReceiptStorageBytes,
                [UsageResource.Ocr] = report.OcrJobs,
                [UsageResource.Embeddings] = report.Embeddings,
            },
            new Dictionary<string, long>(StringComparer.Ordinal)
            {
                [UsageResource.ReceiptStorage] = report.AtReceiptStorageQuota,
                [UsageResource.Ocr] = report.AtOcrQuota,
                [UsageResource.Embeddings] = report.AtEmbeddingsQuota,
            },
            new Dictionary<string, IReadOnlyList<long>>(StringComparer.Ordinal)
            {
                [UsageResource.ReceiptStorage] =
                [
                    .. report.TopReceiptStorage.Select(leader => leader.Amount),
                ],
                [UsageResource.Ocr] = [.. report.TopOcrJobs.Select(leader => leader.Amount)],
                [UsageResource.Embeddings] =
                [
                    .. report.TopEmbeddings.Select(leader => leader.Amount),
                ],
            }
        );
        BackendTelemetry.UsageSnapshot(metrics);
        return metrics;
    }
}
