using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.Api.Contracts;

// Contract schema `PurchaseInboxSource` (2.9.0, MAZ-297): one capture an Inbox item was made
// from. `source` is apple_pay, wallet, wealthsimple or other; `sourceApp` names the app for
// other, else null. `merchant` and `card` are plain text. `capturedAt` is Unix milliseconds.
public sealed record PurchaseInboxSourceResponse(
    string IdempotencyKey,
    string Source,
    string? SourceApp,
    string Merchant,
    string? Card,
    long CapturedAt
)
{
    public static PurchaseInboxSourceResponse Of(StoredPurchaseSource source) =>
        new(
            source.IdempotencyKey,
            source.Source,
            source.SourceApp,
            source.Merchant,
            source.Card,
            source.CapturedAt.ToUnixTimeMilliseconds()
        );
}
