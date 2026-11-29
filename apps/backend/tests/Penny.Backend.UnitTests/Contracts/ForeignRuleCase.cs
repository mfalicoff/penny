using System.Text.Json;

namespace Penny.Backend.UnitTests.Contracts;

// A v4 ledger with a recurring rule in another currency (contract 2.8.0), the day the
// clients materialize it on and the ledger they write. The server never materializes
// rules: it accepts both ledgers as sent.
public sealed record ForeignRuleCase(
    string Name,
    DateOnly Today,
    JsonElement Ledger,
    JsonElement Expected
);
