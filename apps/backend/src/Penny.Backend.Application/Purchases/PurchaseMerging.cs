using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.Application.Purchases;

// The same purchase often reaches the Inbox from two sources a minute apart, a Wallet and a
// Wealthsimple notification for example (MAZ-297). A new capture joins a To review item when
// the amount, currency and merchant (ignoring case) agree, it was captured within
// `Window` of one of the item's sources, and the item has no capture from the same source
// yet: the same source twice is two purchases. Items a split produced never take a capture.
public static class PurchaseMerging
{
    public static readonly TimeSpan Window = TimeSpan.FromMinutes(10);

    // The candidate captured closest to the capture, or null. `items` are the owner's To
    // review items that may still merge (not produced by a split).
    public static StoredPurchase? Candidate(
        PurchaseCapture capture,
        IEnumerable<StoredPurchase> items
    ) =>
        items
            .Where(item =>
                item.Amount == capture.Amount
                && string.Equals(item.Currency, capture.Currency, StringComparison.Ordinal)
                && string.Equals(
                    item.Merchant.Trim(),
                    capture.Merchant.Trim(),
                    StringComparison.OrdinalIgnoreCase
                )
                && !item.Sources.Any(source => SameSource(source, capture))
            )
            .Select(item => (Item: item, Apart: Apart(item, capture)))
            .Where(pair => pair.Apart <= Window)
            .OrderBy(pair => pair.Apart)
            .ThenBy(pair => pair.Item.Id, StringComparer.Ordinal)
            .Select(pair => pair.Item)
            .FirstOrDefault();

    // The item's details once the capture joins it: the richest merchant and card, and the
    // earliest capture time. A merchant in capitals ("SAMPLE CAFE") gives way to one that
    // isn't; Wallet and Apple Pay name the Wallet card the card mapping uses, so their card
    // wins, and any card beats none.
    public static (string Merchant, string? Card, DateTimeOffset CapturedAt) Merge(
        StoredPurchase item,
        PurchaseCapture capture
    )
    {
        var merchant =
            IsAllUpper(item.Merchant) && !IsAllUpper(capture.Merchant)
                ? capture.Merchant
                : item.Merchant;
        var card =
            capture.Card is not null
            && (
                item.Card is null
                || capture.Source is PurchaseSources.Wallet or PurchaseSources.ApplePay
            )
                ? capture.Card
                : item.Card;
        var at = capture.CapturedAt < item.CapturedAt ? capture.CapturedAt : item.CapturedAt;
        return (merchant, card, at);
    }

    // The same source: for another app, the same app name (ignoring case).
    public static bool SameSource(StoredPurchaseSource source, PurchaseCapture capture) =>
        source.Source == capture.Source
        && (
            capture.Source != PurchaseSources.Other
            || string.Equals(
                source.SourceApp,
                capture.SourceApp,
                StringComparison.OrdinalIgnoreCase
            )
        );

    private static TimeSpan Apart(StoredPurchase item, PurchaseCapture capture) =>
        item.Sources.Count == 0
            ? (item.CapturedAt - capture.CapturedAt).Duration()
            : item.Sources.Min(source => (source.CapturedAt - capture.CapturedAt).Duration());

    // Has letters, and none of them lower-case.
    private static bool IsAllUpper(string value) =>
        value.Any(char.IsLetter) && !value.Any(char.IsLower);
}
