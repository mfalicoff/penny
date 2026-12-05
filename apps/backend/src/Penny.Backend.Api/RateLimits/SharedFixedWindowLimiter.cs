using System.Threading.RateLimiting;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Diagnostics;
using Penny.Backend.Application.RateLimits;

namespace Penny.Backend.Api.RateLimits;

// One partition of a fixed-window limit kept in PostgreSQL (MAZ-147), so the limit holds
// however many API processes serve: every request counts in `rate_limit_windows`.
// The synchronous attempt always defers to the asynchronous one, which ASP.NET Core's
// rate-limiting middleware then awaits. When the store can't be reached the request is
// let through (fail open, counted as `penny.rate_limit.store_errors`): the routes behind
// these limits need the same database and fail on their own, and a database outage must
// not turn into a wall of 429s.
public sealed partial class SharedFixedWindowLimiter(
    IRateLimitStore store,
    TimeProvider clock,
    ILogger logger,
    string policy,
    string key,
    int permits,
    TimeSpan window
) : RateLimiter
{
    private long lastUsed = clock.GetTimestamp();

    public override TimeSpan? IdleDuration => clock.GetElapsedTime(Interlocked.Read(ref lastUsed));

    public override RateLimiterStatistics? GetStatistics() => null;

    protected override RateLimitLease AttemptAcquireCore(int permitCount) =>
        permitCount == 0 ? Lease.Acquired : Lease.Deferred;

    protected override async ValueTask<RateLimitLease> AcquireAsyncCore(
        int permitCount,
        CancellationToken cancellationToken
    )
    {
        Interlocked.Exchange(ref lastUsed, clock.GetTimestamp());
        if (permitCount == 0)
            return Lease.Acquired;
        SharedHit hit;
        try
        {
            hit = await SharedWindow.HitAsync(
                store,
                policy,
                key,
                window,
                clock.GetUtcNow(),
                cancellationToken
            );
        }
        catch (Exception error) when (error is not OperationCanceledException)
        {
            StoreFailed(logger, policy, error.GetType().Name);
            BackendTelemetry.RateLimitStoreFailed(policy);
            return Lease.Acquired;
        }
        return hit.Hits <= permits ? Lease.Acquired : Lease.Rejected(hit.RetryAfter);
    }

    [LoggerMessage(
        Level = LogLevel.Warning,
        Message = "Rate limit store unavailable for {Policy} ({ExceptionType}); request allowed"
    )]
    private static partial void StoreFailed(ILogger logger, string policy, string exceptionType);

    private sealed class Lease(bool acquired, TimeSpan? retryAfter) : RateLimitLease
    {
        public static readonly Lease Acquired = new(true, null);

        // Not a refusal: the middleware awaits AcquireAsync next.
        public static readonly Lease Deferred = new(false, null);

        public static Lease Rejected(TimeSpan retryAfter) => new(false, retryAfter);

        public override bool IsAcquired => acquired;

        public override IEnumerable<string> MetadataNames =>
            retryAfter is null ? [] : [MetadataName.RetryAfter.Name];

        public override bool TryGetMetadata(string metadataName, out object? metadata)
        {
            if (retryAfter is { } value && metadataName == MetadataName.RetryAfter.Name)
            {
                metadata = value;
                return true;
            }
            metadata = null;
            return false;
        }
    }
}
