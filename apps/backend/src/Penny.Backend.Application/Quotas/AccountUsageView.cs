namespace Penny.Backend.Application.Quotas;

// `ResetsAt` is when the monthly counts start again (the next UTC month).
public sealed record AccountUsageView(
    UsageMeasure ReceiptStorage,
    UsageMeasure Ocr,
    UsageMeasure Embeddings,
    DateTimeOffset ResetsAt
);
