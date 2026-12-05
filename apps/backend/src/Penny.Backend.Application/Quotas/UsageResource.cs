namespace Penny.Backend.Application.Quotas;

// Metered resources stored in `account_usage.resource` and used as telemetry values.
public static class UsageResource
{
    public const string ReceiptStorage = "receipt_storage";
    public const string Ocr = "ocr";
    public const string Embeddings = "embeddings";
}
