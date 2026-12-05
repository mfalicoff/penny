namespace Penny.Backend.Application.Quotas;

// Per-account quotas (MAZ-147, `Quotas__*`). Null means unlimited, which is the default:
// a self-hosted server meters usage but limits nothing unless the operator sets a quota.
public sealed record QuotaSettings(
    long? ReceiptStorageBytes,
    long? OcrJobsPerMonth,
    long? EmbeddingsPerMonth
)
{
    public static readonly QuotaSettings Unlimited = new(null, null, null);

    // Quotas reset at the start of each UTC calendar month.
    public static DateOnly MonthOf(DateTimeOffset now)
    {
        var utc = now.UtcDateTime;
        return new DateOnly(utc.Year, utc.Month, 1);
    }
}
