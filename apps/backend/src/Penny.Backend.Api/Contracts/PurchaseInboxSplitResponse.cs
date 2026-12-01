namespace Penny.Backend.Api.Contracts;

// Contract schema `PurchaseInboxSplit` (2.9.0, MAZ-297): the items a split produced, one per
// source, the original first.
public sealed record PurchaseInboxSplitResponse(IReadOnlyList<PurchaseInboxItemResponse> Items);
