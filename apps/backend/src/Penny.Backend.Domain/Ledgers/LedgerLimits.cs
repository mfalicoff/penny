namespace Penny.Backend.Domain.Ledgers;

// Bounds and choices of the v4 ledger, shared with the iOS and web clients.
public static class LedgerLimits
{
    public const int IdLength = 100;
    public const long MaxCents = 99_999_999_999;

    // Number.MAX_SAFE_INTEGER: the largest integer a JavaScript client holds exactly.
    public const long MaxSafeInteger = 9_007_199_254_740_991;
    public const int MaxAccounts = 300;
    public const int MaxTrips = 300;
    public const int MaxCategories = 300;
    public const int MaxTransactions = 100_000;
    public const int MaxRecurring = 1000;

    // How many people split an expense, the person included (contract 2.2.0).
    public const int MinParticipants = 2;
    public const int MaxParticipants = 100;

    // Recurring suggestions the person dismissed (contract 2.3.0): opaque, unique strings.
    public const int MaxDismissedSuggestions = 500;
    public const int DismissedSuggestionLength = 200;

    // Home currencies (contract 2.7.0, MAZ-151 phase 3): every listed currency; before,
    // CAD, USD, EUR or GBP.
    public static readonly IReadOnlyList<string> Currencies =
    [
        .. Ledgers.Currencies.All.Select(currency => currency.Code),
    ];
    public static readonly IReadOnlyList<string> Kinds = ["income", "expense", "investment"];
    public static readonly IReadOnlyList<string> AccountTypes = ["bank", "credit", "cash", "other"];
    public static readonly IReadOnlyList<string> Frequencies = ["weekly", "monthly", "yearly"];
}
