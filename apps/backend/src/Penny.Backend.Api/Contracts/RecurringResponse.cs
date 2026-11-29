using System.Text.Json.Serialization;
using Penny.Backend.Domain.Ledgers;

namespace Penny.Backend.Api.Contracts;

public sealed record RecurringResponse(
    string Id,
    string Title,
    string Kind,
    long Total,
    long Share,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] int? Participants,
    string CategoryId,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? AccountId,
    string Date,
    string Note,
    // Contract 2.8.0 (MAZ-151): a rule in another currency.
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] long? OriginalAmount,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        string? OriginalCurrency,
    [property: JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] string? Rate,
    string Frequency,
    string NextDate,
    int AnchorDay,
    bool Active
)
{
    public static RecurringResponse From(RecurringRule rule) =>
        new(
            rule.Id,
            rule.Title,
            rule.Kind,
            rule.Total,
            rule.Share,
            rule.Participants,
            rule.CategoryId,
            rule.AccountId,
            LedgerDates.Write(rule.Date),
            rule.Note,
            rule.Foreign?.OriginalAmount,
            rule.Foreign?.OriginalCurrency,
            rule.Foreign?.Rate,
            rule.Frequency,
            LedgerDates.Write(rule.NextDate),
            rule.AnchorDay,
            rule.Active
        );
}
