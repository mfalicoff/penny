namespace Penny.Backend.Application.Abstractions.Persistence;

// The shared fixed-window counters behind every rate limit (MAZ-147). Each call counts
// one request atomically and returns the window's count including it, so limits hold
// across any number of API processes.
public interface IRateLimitStore
{
    Task<long> HitAsync(
        string policy,
        string partitionHash,
        DateTimeOffset windowStart,
        DateTimeOffset expiresAt,
        CancellationToken cancellationToken
    );

    // Deletes windows that ended before `now`; returns how many.
    Task<int> PurgeAsync(DateTimeOffset now, CancellationToken cancellationToken);
}
