namespace Penny.Backend.Application.Abstractions.Persistence;

// Up to `Limit` hits in sort order, the authorized match count and the names of the
// viewer's receipts linked by personal hits. `HomeCurrency` (contract 2.7.0) is the viewer's
// ledger currency, read in the same snapshot when the page has shared hits (null otherwise,
// or when they have no ledger).
public sealed record StoredSearchPage(
    long TotalCount,
    IReadOnlyList<StoredSearchHit> Hits,
    IReadOnlyDictionary<string, StoredReceiptInfo> Receipts,
    string? HomeCurrency = null
);
