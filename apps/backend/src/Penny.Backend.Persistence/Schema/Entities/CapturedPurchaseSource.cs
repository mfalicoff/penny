namespace Penny.Backend.Persistence.Schema.Entities;

// One capture an Inbox item was made from (MAZ-297): an Apple Pay tap or a Wallet,
// Wealthsimple or other app notification, with what it said. The idempotency key is
// stored once per user, whichever item the capture joined.
public sealed class CapturedPurchaseSource
{
    public required string UserId { get; set; }
    public required string IdempotencyKey { get; set; }
    public required string PurchaseId { get; set; }

    // apple_pay, wallet, wealthsimple or other; `SourceApp` names the app for other only.
    public required string Source { get; set; }
    public string? SourceApp { get; set; }
    public required string Merchant { get; set; }
    public string? Card { get; set; }
    public DateTimeOffset CapturedAt { get; set; }
}
