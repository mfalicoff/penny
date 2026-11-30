namespace Penny.Backend.Application.Abstractions.Persistence;

// A validated capture from a device. `IdempotencyKey` is the device's own id for the tap
// or notification, so a retried upload finds the item it already made. `Source` says where
// it came from (`PurchaseSources`, MAZ-297); `SourceApp` names the app for `other` only.
public sealed record PurchaseCapture(
    string IdempotencyKey,
    string Merchant,
    long Amount,
    string Currency,
    string? Card,
    DateTimeOffset CapturedAt,
    string Source,
    string? SourceApp
);
