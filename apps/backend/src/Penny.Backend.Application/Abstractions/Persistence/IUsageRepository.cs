using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Application.Abstractions.Persistence;

// Per-account usage (MAZ-147): receipt storage is the sum of the account's receipts,
// OCR and embeddings are the metered counts of a calendar month.
public interface IUsageRepository
{
    Task<AccountUsageSnapshot> ReadAsync(
        string userId,
        DateOnly month,
        CancellationToken cancellationToken
    );

    // Totals across every account and the largest accounts per resource, for the
    // operators' cost dashboard.
    Task<UsageReport> ReportAsync(
        DateOnly month,
        int top,
        QuotaSettings quotas,
        CancellationToken cancellationToken
    );
}
