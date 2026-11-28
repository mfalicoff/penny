using Penny.Backend.Domain.Households;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.Households;

public sealed class HouseholdSettlementTests
{
    [Fact]
    public void whenMonthsOffsetEachOther_IsSettled_ShouldStillRequireEveryMonth()
    {
        BalanceContribution[] contributions =
        [
            new("2026-09", "alex", 9000),
            new("2026-09", "alex", -4500),
            new("2026-09", "bea", -4500),
            new("2026-10", "bea", 4500),
            new("2026-10", "alex", -4500),
        ];
        HouseholdSettlement.IsSettled(contributions, "bea").ShouldBeFalse();
        HouseholdSettlement.IsSettled(contributions, "cam").ShouldBeTrue();
        HouseholdSettlement.IsSettled(contributions).ShouldBeFalse();

        BalanceContribution[] repaid =
        [
            .. contributions,
            new("2026-09", "bea", 4500),
            new("2026-09", "alex", -4500),
        ];
        HouseholdSettlement.IsSettled(repaid, "alex").ShouldBeFalse();
        HouseholdSettlement
            .IsSettled([.. repaid, new("2026-10", "alex", 4500), new("2026-10", "bea", -4500)])
            .ShouldBeTrue();
    }

    [Fact]
    public void whenTripDebtsNetAcrossMonths_IsSettled_ShouldUseTheWholeTrip()
    {
        // Bea owes alex 45.00 in September, alex owes bea 45.00 in October: a household
        // is unsettled in both months, a trip is settled as a whole.
        BalanceContribution[] contributions =
        [
            new("2026-09", "alex", 9000),
            new("2026-09", "alex", -4500),
            new("2026-09", "bea", -4500),
            new("2026-10", "bea", 9000),
            new("2026-10", "bea", -4500),
            new("2026-10", "alex", -4500),
        ];
        var trip = new TripDates(new(2026, 9, 25), new(2026, 10, 5));
        HouseholdSettlement.IsSettled(contributions, "bea", null).ShouldBeFalse();
        HouseholdSettlement.IsSettled(contributions, trip: null).ShouldBeFalse();
        HouseholdSettlement.IsSettled(contributions, "bea", trip).ShouldBeTrue();
        HouseholdSettlement.IsSettled(contributions, trip).ShouldBeTrue();
        TripSettlement.Balances(contributions).ShouldBe([new("alex", 0), new("bea", 0)]);

        // What is left once every month is added up still blocks a trip: bea owes 60.00
        // from September, repays 20.00 in November.
        BalanceContribution[] owed =
        [
            new("2026-09", "alex", 6000),
            new("2026-09", "bea", -6000),
            new("2026-10", "bea", 6000),
            new("2026-10", "bea", -6000),
            new("2026-10", "alex", -3000),
            new("2026-10", "alex", 3000),
            new("2026-11", "bea", 2000),
            new("2026-11", "alex", -2000),
        ];
        TripSettlement.IsSettled(owed, "bea").ShouldBeFalse();
        TripSettlement.IsSettled(owed, "cam").ShouldBeTrue();
        TripSettlement.IsSettled(owed).ShouldBeFalse();
        TripSettlement.Balances(owed).ShouldBe([new("alex", 4000), new("bea", -4000)]);
    }

    [Theory]
    [InlineData("2026-10-05", true, false)]
    [InlineData("2026-10-06", true, true)]
    [InlineData("2026-10-06", false, false)]
    [InlineData("2026-09-01", true, false)]
    public void whenTripHasEnded_IsOverdue_ShouldNeedASuggestion(
        string today,
        bool hasSuggestions,
        bool expected
    ) =>
        TripSettlement
            .IsOverdue(
                new TripDates(new(2026, 9, 25), new(2026, 10, 5)),
                DateOnly.Parse(today, System.Globalization.CultureInfo.InvariantCulture),
                hasSuggestions
            )
            .ShouldBe(expected);

    [Fact]
    public void whenNoActivity_IsSettled_ShouldBeTrue()
    {
        HouseholdSettlement.IsSettled([]).ShouldBeTrue();
        HouseholdSettlement.IsSettled([], "alex").ShouldBeTrue();
    }

    [Fact]
    public void whenUserIdsDifferOnlyInCase_IsSettled_ShouldCompareOrdinally() =>
        HouseholdSettlement
            .IsSettled([new("2026-09", "Alex", 1), new("2026-09", "alex", -1)], "alex")
            .ShouldBeFalse();
}
