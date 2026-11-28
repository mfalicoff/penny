using Penny.Backend.Domain.Ledgers;

namespace Penny.Backend.Domain.Households;

// Shared expenses in several currencies (MAZ-151 phase 2, contract 2.6.0), ported from
// apps/web/src/domain/households.ts; contracts/fixtures/shared-currency.json holds the
// golden cases (SharedCurrencyFixtureTests). A household's (or shared trip's) currency is
// the one its balances and settle-up use. A shared expense paid in another currency also
// carries the amount paid, that currency and the rate (household units per unit); its
// total and splits are that amount converted at the expense date's rate, so balances never
// move later. Each member sees the expense in their own home currency too.
public static class SharedCurrency
{
    // Why the foreign-amount fields of a shared expense are invalid, or null when they're
    // fine (`sharedExpenseCurrencyProblem`): the personal entry rules, with the household's
    // currency in place of the home currency.
    public static string? ExpenseProblem(
        long totalCents,
        ForeignAmount? foreign,
        string householdCurrency
    ) =>
        Currencies.ForeignAmountProblem(
            totalCents,
            foreign?.OriginalAmount,
            foreign?.OriginalCurrency,
            foreign?.Rate,
            foreign?.RateStatus,
            foreign?.RateDate,
            householdCurrency
        );

    // A member's view of a shared expense in their home currency (`memberAmounts`). The
    // expense converts from what was paid (its original amount, or its total when it was
    // paid in the household's currency) at `rate`, the home units per unit of that
    // currency for the expense's date, rounded once, half up. Paid in the home currency,
    // the amount is exact and no rate is needed. The share keeps its proportion of the
    // total (half up), so a whole share stays whole. Null when a rate is needed and none
    // is known.
    public static MemberHomeAmount? MemberAmounts(
        long totalCents,
        long? originalAmount,
        string? originalCurrency,
        long shareCents,
        string householdCurrency,
        string home,
        string? rate
    )
    {
        var source = originalCurrency ?? householdCurrency;
        var amount = originalAmount ?? totalCents;
        long total;
        if (string.Equals(householdCurrency, home, StringComparison.Ordinal))
            total = totalCents;
        else if (string.Equals(source, home, StringComparison.Ordinal))
            total = amount;
        else if (rate is null)
            return null;
        else
            total = Currencies.ConvertAmount(amount, source, rate, home);
        return new(total, Currencies.ProportionHalfUp(shareCents, totalCents, total));
    }

    // The total and splits of a shared expense paid in another currency at a new rate
    // (MAZ-151 phase 3: the server replaces a provisional rate with the published one,
    // docs/reference/shared-expenses.md#provisional-rates). The total is what was paid,
    // converted again (rounded once, half up). An equal split is divided again among the
    // same members with the equal rule (remainder one unit each to the first ids). An exact
    // or percentage split keeps each share's proportion of the old total: floor shares, and
    // the units left over one each to the largest remainders, ties to the lower id (the
    // percentage rule's remainder, with the old shares as weights; the percentages
    // themselves aren't stored). An unchanged total keeps the splits as they are.
    public static (long TotalCents, IReadOnlyList<SplitShare> Splits) Reconvert(
        ForeignAmount foreign,
        string householdCurrency,
        string rate,
        string splitMode,
        long totalCents,
        IReadOnlyList<SplitShare> splits
    )
    {
        var total = Currencies.ConvertAmount(
            foreign.OriginalAmount,
            foreign.OriginalCurrency,
            rate,
            householdCurrency
        );
        if (total <= 0 || total > LedgerLimits.MaxCents)
            throw new ArgumentOutOfRangeException(
                nameof(rate),
                "The converted total is outside the amounts an expense may hold."
            );
        if (total == totalCents)
            return (total, splits);
        if (string.Equals(splitMode, ExpenseSplit.Equal, StringComparison.Ordinal))
            return (total, HouseholdSplits.Equal(total, splits.Select(share => share.UserId)));
        return (total, Proportional(total, totalCents, splits));
    }

    private static IReadOnlyList<SplitShare> Proportional(
        long total,
        long oldTotal,
        IReadOnlyList<SplitShare> splits
    )
    {
        if (oldTotal <= 0 || splits.Sum(share => share.AmountCents) != oldTotal)
            throw new ArgumentException("Shares must add up to the expense total.");
        var ordered = splits.OrderBy(share => share.UserId, StringComparer.Ordinal).ToList();
        var amounts = new long[ordered.Count];
        var leftovers = new Int128[ordered.Count];
        for (var index = 0; index < ordered.Count; index++)
        {
            var scaled = (Int128)ordered[index].AmountCents * total;
            amounts[index] = (long)(scaled / oldTotal);
            leftovers[index] = scaled % oldTotal;
        }
        var left = total - amounts.Sum();
        foreach (
            var index in Enumerable
                .Range(0, ordered.Count)
                .OrderByDescending(index => leftovers[index])
                .ThenBy(index => ordered[index].UserId, StringComparer.Ordinal)
        )
        {
            if (left-- <= 0)
                break;
            amounts[index]++;
        }
        return [.. ordered.Select((share, index) => new SplitShare(share.UserId, amounts[index]))];
    }

    // Balances and suggested payments shown in another currency (`settleIn`, "Settle
    // in"), at one rate (`to` units per unit of `from`, today's). Payments are suggested
    // in the household's currency first, then each figure is converted on its own, half
    // up, keeping its sign. Recording a payment still records the household-currency
    // amount.
    public static SettledIn SettleIn(
        IReadOnlyList<MemberBalance> balances,
        string from,
        string to,
        string rate
    )
    {
        var suggestions = MonthlySettlement.Suggest(balances);
        long Convert(long value)
        {
            if (string.Equals(from, to, StringComparison.Ordinal))
                return value;
            var converted = Currencies.ConvertAmount(Math.Abs(value), from, rate, to);
            return value < 0 ? -converted : converted;
        }
        return new(
            [
                .. balances.Select(item => new MemberBalance(
                    item.UserId,
                    Convert(item.BalanceCents)
                )),
            ],
            [.. suggestions.Select(item => item with { AmountCents = Convert(item.AmountCents) })]
        );
    }
}
