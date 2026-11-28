namespace Penny.Backend.Application.Abstractions.Persistence;

// A live shared expense of an unarchived household whose rate is still provisional
// (MAZ-151 phase 3): what the rate finaliser needs to look up the published rate before it
// locks the household and re-reads the expense.
public sealed record ProvisionalExpense(
    string Id,
    string HouseholdId,
    string HouseholdCurrency,
    DateOnly Date,
    string OriginalCurrency
);
