namespace Penny.Backend.Application.Abstractions.Persistence;

public sealed record StoredRecurring(
    string Id,
    string Title,
    string Kind,
    long TotalCents,
    long ShareCents,
    int? Participants,
    string CategoryId,
    string? AccountId,
    DateOnly StartDate,
    string Note,
    string Frequency,
    DateOnly NextDate,
    short AnchorDay,
    bool Active,
    // Contract 2.8.0 (MAZ-151): all three, or none.
    long? OriginalAmount,
    string? OriginalCurrency,
    string? Rate
);
