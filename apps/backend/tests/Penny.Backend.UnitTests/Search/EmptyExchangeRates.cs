using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.UnitTests.Search;

// A rate cache that was never filled: shared results get home amounts only when they were
// paid in the viewer's currency.
internal sealed class EmptyExchangeRates : IExchangeRateRepository
{
    public Task<DateOnly?> LatestDateAsync(CancellationToken cancellationToken) =>
        Task.FromResult<DateOnly?>(null);

    public Task<DateOnly?> LatestOnOrBeforeAsync(
        DateOnly date,
        CancellationToken cancellationToken
    ) => Task.FromResult<DateOnly?>(null);

    public Task<IReadOnlyList<StoredRate>> ReadAsync(
        DateOnly date,
        CancellationToken cancellationToken
    ) => Task.FromResult<IReadOnlyList<StoredRate>>([]);

    public Task<int> UpsertAsync(
        IReadOnlyList<StoredRate> rates,
        CancellationToken cancellationToken
    ) => throw new NotSupportedException();
}
