namespace Penny.Backend.Application.Abstractions.Persistence;

// One capture an Inbox item was made from (MAZ-297): an Apple Pay tap or a notification from
// Wallet, Wealthsimple or another app, with what that capture said.
public sealed record StoredPurchaseSource(
    string IdempotencyKey,
    string Source,
    string? SourceApp,
    string Merchant,
    string? Card,
    DateTimeOffset CapturedAt
);
