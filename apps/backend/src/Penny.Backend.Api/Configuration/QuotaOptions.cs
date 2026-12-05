using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Api.Configuration;

// Per-account quotas (MAZ-147). Unset or 0 means unlimited, the default, so a self-hosted
// server limits nothing unless its operator sets a quota. Usage is metered either way
// (GET /api/usage and the usage dashboard).
public static class QuotaOptions
{
    public static QuotaSettings Read(IConfiguration configuration)
    {
        var storage = BackendOptions.ReadBounded(
            configuration,
            "Quotas:ReceiptStorageMegabytes",
            0,
            0,
            10_000_000
        );
        var ocr = BackendOptions.ReadBounded(
            configuration,
            "Quotas:OcrJobsPerMonth",
            0,
            0,
            100_000_000
        );
        var embeddings = BackendOptions.ReadBounded(
            configuration,
            "Quotas:EmbeddingsPerMonth",
            0,
            0,
            1_000_000_000
        );
        return new(
            storage == 0 ? null : storage * 1024L * 1024L,
            ocr == 0 ? null : ocr,
            embeddings == 0 ? null : embeddings
        );
    }
}
