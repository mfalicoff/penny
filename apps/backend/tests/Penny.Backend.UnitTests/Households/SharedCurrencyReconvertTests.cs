using Penny.Backend.Domain.Households;
using Penny.Backend.Domain.Ledgers;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.Households;

// MAZ-151 phase 3: a shared expense's provisional rate replaced by the published one.
public sealed class SharedCurrencyReconvertTests
{
    // 100.00 CAD in a euro trip at Monday's 0.682361 EUR per CAD, provisionally.
    private static readonly ForeignAmount Museum = new(
        10000,
        "CAD",
        "0.682361",
        Currencies.Provisional,
        new DateOnly(2026, 11, 9)
    );

    private static (long Total, long[] Amounts) Reconvert(
        string mode,
        long total,
        params (string UserId, long Amount)[] splits
    ) => Reconvert(Museum, "EUR", "0.681663", mode, total, splits);

    private static (long Total, long[] Amounts) Reconvert(
        ForeignAmount foreign,
        string household,
        string rate,
        string mode,
        long total,
        params (string UserId, long Amount)[] splits
    )
    {
        var (newTotal, shares) = SharedCurrency.Reconvert(
            foreign,
            household,
            rate,
            mode,
            total,
            [.. splits.Select(split => new SplitShare(split.UserId, split.Amount))]
        );
        shares.Sum(share => share.AmountCents).ShouldBe(newTotal);
        return (newTotal, [.. shares.Select(share => share.AmountCents)]);
    }

    [Fact]
    public void whenSplitEqually_Reconvert_ShouldDivideTheNewTotalAgain()
    {
        // 100.00 CAD at 0.681663 is 68.17 EUR: 22.73, 22.72, 22.72.
        var (total, amounts) = Reconvert(
            ExpenseSplit.Equal,
            6824,
            ("alex", 2275),
            ("bea", 2275),
            ("cam", 2274)
        );
        total.ShouldBe(6817);
        amounts.ShouldBe([2273L, 2272L, 2272L]);
    }

    [Fact]
    public void whenSplitExactly_Reconvert_ShouldKeepEachSharesProportion()
    {
        // 50.00, 18.24 of 68.24 carried to 68.17: 49.9487…, 18.2212… → 49.95, 18.22.
        var (total, amounts) = Reconvert(ExpenseSplit.Exact, 6824, ("bea", 1824), ("alex", 5000));
        total.ShouldBe(6817);
        amounts.ShouldBe([4995L, 1822L]);
    }

    [Fact]
    public void whenSharesTie_Reconvert_ShouldGiveTheLeftoverToTheLowerId()
    {
        // 34.12 each of 68.24 carried to 68.17: 34.085 each, one unit to alex.
        var (_, amounts) = Reconvert(ExpenseSplit.Percent, 6824, ("bea", 3412), ("alex", 3412));
        amounts.ShouldBe([3409L, 3408L]);
    }

    [Fact]
    public void whenAShareIsZero_Reconvert_ShouldKeepItZero()
    {
        var (_, amounts) = Reconvert(ExpenseSplit.Exact, 6824, ("alex", 6824), ("bea", 0));
        amounts.ShouldBe([6817L, 0L]);
    }

    [Fact]
    public void whenTheTotalDoesNotChange_Reconvert_ShouldKeepTheSplits()
    {
        var (total, amounts) = Reconvert(
            Museum,
            "EUR",
            "0.6824",
            ExpenseSplit.Exact,
            6824,
            ("alex", 6000),
            ("bea", 824)
        );
        total.ShouldBe(6824);
        amounts.ShouldBe([6000L, 824L]);
    }

    [Fact]
    public void whenHouseholdHasNoMinorUnits_Reconvert_ShouldRoundToWholeUnits()
    {
        // 60.00 USD in a yen household: at 161.2 it was 9672 yen, at 161.23 9674 (half up).
        var dinner = new ForeignAmount(6000, "USD", "161.2", Currencies.Provisional, null);
        var (total, amounts) = Reconvert(
            dinner,
            "JPY",
            "161.23",
            ExpenseSplit.Equal,
            9672,
            ("alex", 4836),
            ("bea", 4836)
        );
        total.ShouldBe(9674);
        amounts.ShouldBe([4837L, 4837L]);
    }

    [Fact]
    public void whenHouseholdHasThreeMinorUnits_Reconvert_ShouldConvertToFils()
    {
        // 85.00 EUR in a dinar household: 28.152 KWD at 0.3312, 28.178 at 0.33150.
        var paid = new ForeignAmount(8500, "EUR", "0.3312", Currencies.Provisional, null);
        var (total, amounts) = Reconvert(
            paid,
            "KWD",
            "0.3315",
            ExpenseSplit.Exact,
            28152,
            ("alex", 20000),
            ("bea", 8152)
        );
        total.ShouldBe(28178);
        amounts.ShouldBe([20018L, 8160L]);
    }

    [Fact]
    public void whenConversionRoundsToNothing_Reconvert_ShouldRefuse() =>
        Should.Throw<ArgumentOutOfRangeException>(() =>
            Reconvert(
                new ForeignAmount(1, "JPY", "0.0093", Currencies.Provisional, null),
                "CAD",
                "0.0001",
                ExpenseSplit.Equal,
                1,
                ("alex", 1)
            )
        );
}
