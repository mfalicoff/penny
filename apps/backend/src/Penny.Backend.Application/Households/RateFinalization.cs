namespace Penny.Backend.Application.Households;

// One pass of the shared rate finaliser: expenses given their published rate, expenses
// kept at their provisional rate because their amounts are settled, and candidates left
// for a later pass (changed meanwhile, or no published rate for them yet). Counts only.
public sealed record RateFinalization(int Finalized, int Kept, int Skipped);
