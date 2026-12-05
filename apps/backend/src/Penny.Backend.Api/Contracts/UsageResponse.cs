using Penny.Backend.Application.Quotas;

namespace Penny.Backend.Api.Contracts;

// Contract schema `Usage` (MAZ-147). `limit` is null when the server sets no quota for
// the resource. Storage counts every receipt the account owns; `ocrJobs` (receipt text
// extraction attempts) and `embeddings` (passages embedded for search) count the
// current UTC month and start again at `resetsAt`.
public sealed record UsageResponse(
    UsageMeasureResponse ReceiptStorageBytes,
    UsageMeasureResponse OcrJobs,
    UsageMeasureResponse Embeddings,
    DateTimeOffset ResetsAt
)
{
    public static UsageResponse From(AccountUsageView view) =>
        new(
            UsageMeasureResponse.From(view.ReceiptStorage),
            UsageMeasureResponse.From(view.Ocr),
            UsageMeasureResponse.From(view.Embeddings),
            view.ResetsAt
        );
}
