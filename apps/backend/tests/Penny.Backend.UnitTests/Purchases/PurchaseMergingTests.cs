using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Purchases;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.Purchases;

// Which To review item a capture joins, and the details the merged item keeps (MAZ-297).
// All merchants, cards and amounts are synthetic.
public sealed class PurchaseMergingTests
{
    private static readonly DateTimeOffset At = new(2026, 11, 20, 15, 0, 0, TimeSpan.Zero);

    private static PurchaseCapture Capture(
        string source,
        string merchant = "Sample Cafe",
        string? card = null,
        int minutes = 0,
        string? app = null,
        long amount = 1234
    ) =>
        new(
            $"key-{source}-{minutes}",
            merchant,
            amount,
            "CAD",
            card,
            At.AddMinutes(minutes),
            source,
            app
        );

    private static StoredPurchase Item(string id, params PurchaseCapture[] captures) =>
        new(
            id,
            captures[0].Merchant,
            captures[0].Amount,
            captures[0].Currency,
            captures[0].Card,
            captures.Min(capture => capture.CapturedAt),
            At,
            "to_review",
            null,
            null,
            null,
            null,
            [
                .. captures.Select(capture => new StoredPurchaseSource(
                    capture.IdempotencyKey,
                    capture.Source,
                    capture.SourceApp,
                    capture.Merchant,
                    capture.Card,
                    capture.CapturedAt
                )),
            ]
        );

    [Fact]
    public void whenSeveralItemsQualify_Candidate_ShouldPickTheClosestCapture()
    {
        var far = Item("far", Capture(PurchaseSources.Wallet, minutes: -9));
        var near = Item("near", Capture(PurchaseSources.Wallet, minutes: -2));
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wealthsimple, "SAMPLE CAFE"), [far, near])
            ?.Id.ShouldBe("near");
    }

    [Fact]
    public void whenSourceRepeatsOrTooFarOrAmountDiffers_Candidate_ShouldFindNone()
    {
        var wallet = Item("wallet", Capture(PurchaseSources.Wallet));
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wallet, minutes: 1), [wallet])
            .ShouldBeNull();
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wealthsimple, minutes: 11), [wallet])
            .ShouldBeNull();
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wealthsimple, amount: 1235), [wallet])
            .ShouldBeNull();
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wealthsimple, "Sample Market"), [wallet])
            .ShouldBeNull();
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Wealthsimple, minutes: 10), [wallet])
            ?.Id.ShouldBe("wallet", "the window is inclusive");
        var amex = Item("amex", Capture(PurchaseSources.Other, app: "Amex"));
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Other, app: "AMEX", minutes: 1), [amex])
            .ShouldBeNull();
        PurchaseMerging
            .Candidate(Capture(PurchaseSources.Other, app: "Bank", minutes: 1), [amex])
            ?.Id.ShouldBe("amex");
    }

    [Fact]
    public void whenCaptureJoins_Merge_ShouldKeepTheRichestDetailsAndEarliestTime()
    {
        var shouted = Item(
            "item",
            Capture(PurchaseSources.Wealthsimple, "SAMPLE CAFE", minutes: 1)
        );
        PurchaseMerging
            .Merge(shouted, Capture(PurchaseSources.Wallet, card: "Sample Card"))
            .ShouldBe(("Sample Cafe", "Sample Card", At));

        var wallet = Item("item", Capture(PurchaseSources.Wallet, card: "Sample Card"));
        PurchaseMerging
            .Merge(wallet, Capture(PurchaseSources.Wealthsimple, "SAMPLE CAFE", "Other Card", 1))
            .ShouldBe(("Sample Cafe", "Sample Card", At));
        PurchaseMerging
            .Merge(wallet, Capture(PurchaseSources.ApplePay, card: "Tap Card", minutes: 1))
            .Card.ShouldBe("Tap Card");
    }
}
