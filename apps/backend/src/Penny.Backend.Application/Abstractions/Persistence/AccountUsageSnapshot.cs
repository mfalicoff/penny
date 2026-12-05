namespace Penny.Backend.Application.Abstractions.Persistence;

public sealed record AccountUsageSnapshot(long ReceiptStorageBytes, long OcrJobs, long Embeddings);
