namespace Penny.Backend.Application.Diagnostics;

// One usage snapshot for the gauges (MAZ-147), keyed by `UsageResource` values. `Top`
// holds the largest accounts' amounts, largest first; it never holds account ids.
public sealed record UsageMetrics(
    long Accounts,
    IReadOnlyDictionary<string, long> Totals,
    IReadOnlyDictionary<string, long> AtQuota,
    IReadOnlyDictionary<string, IReadOnlyList<long>> Top
);
