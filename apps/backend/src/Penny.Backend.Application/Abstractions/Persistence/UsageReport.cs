namespace Penny.Backend.Application.Abstractions.Persistence;

// Server-wide usage for one month: totals, how many accounts reached each quota, and the
// largest accounts per resource (opaque account ids, for the `usage` command; telemetry
// exports only their amounts by rank).
public sealed record UsageReport(
    long Accounts,
    long ReceiptStorageBytes,
    long OcrJobs,
    long Embeddings,
    long AtReceiptStorageQuota,
    long AtOcrQuota,
    long AtEmbeddingsQuota,
    IReadOnlyList<UsageLeader> TopReceiptStorage,
    IReadOnlyList<UsageLeader> TopOcrJobs,
    IReadOnlyList<UsageLeader> TopEmbeddings
);
