namespace Penny.Backend.Domain.Households;

// Whole-trip settlement rules (`calculateTripBalances` in
// apps/web/src/domain/households.ts). A shared trip settles as a whole: every live
// expense and every reimbursement counts, whatever its month, so a credit in one month
// offsets a debt in another. There is no month-end cutoff. Suggestions use the same
// greedy rule as a month (`MonthlySettlement.Suggest`). Integer cents only, ordinal id
// order.
public static class TripSettlement
{
    // Every member with a contribution in any month, ordered by id.
    public static IReadOnlyList<MemberBalance> Balances(
        IEnumerable<BalanceContribution> contributions
    )
    {
        var balances = new Dictionary<string, long>(StringComparer.Ordinal);
        foreach (var contribution in contributions)
            balances[contribution.UserId] = checked(
                balances.GetValueOrDefault(contribution.UserId) + contribution.Cents
            );
        return
        [
            .. balances
                .OrderBy(balance => balance.Key, StringComparer.Ordinal)
                .Select(balance => new MemberBalance(balance.Key, balance.Value)),
        ];
    }

    // A member may leave the trip when their whole-trip balance is zero.
    public static bool IsSettled(IEnumerable<BalanceContribution> contributions, string userId) =>
        Balances(contributions)
            .All(balance =>
                !string.Equals(balance.UserId, userId, StringComparison.Ordinal)
                || balance.BalanceCents == 0
            );

    // A trip may be archived when every member's whole-trip balance is zero.
    public static bool IsSettled(IEnumerable<BalanceContribution> contributions) =>
        Balances(contributions).All(balance => balance.BalanceCents == 0);

    // Overdue: the trip ended before `today` (the UTC calendar day) and still has a
    // suggestion.
    public static bool IsOverdue(TripDates trip, DateOnly today, bool hasSuggestions) =>
        hasSuggestions && trip.End < today;
}
