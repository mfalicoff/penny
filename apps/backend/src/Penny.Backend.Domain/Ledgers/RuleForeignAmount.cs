namespace Penny.Backend.Domain.Ledgers;

// What a personal recurring rule in another currency carries (contract 2.8.0, MAZ-151):
// its amount in integer minor units of `OriginalCurrency` and the canonical rate its home
// amounts were converted at. The rule's `Total` is `OriginalAmount × Rate`, rounded once,
// half up. Unlike an entry's ForeignAmount it has no rate status or publication date:
// those belong to the entries the clients record from it.
public sealed record RuleForeignAmount(long OriginalAmount, string OriginalCurrency, string Rate);
