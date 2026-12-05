namespace Penny.Backend.Persistence.Schema.Entities;

// Metered background work per account and calendar month (MAZ-147): receipt text
// extractions started (`ocr`) and passages embedded for search (`embeddings`). Quotas
// compare against the current UTC month's row; receipt storage is not stored here, it
// is the sum of the account's receipts.
public sealed class AccountUsage
{
    public required string UserId { get; set; }
    public DateOnly Month { get; set; }
    public required string Resource { get; set; }
    public long Amount { get; set; }
}
