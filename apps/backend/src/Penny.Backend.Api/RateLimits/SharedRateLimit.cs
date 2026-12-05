using System.Threading.RateLimiting;
using Microsoft.AspNetCore.Http;
using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.Api.RateLimits;

// The partition every rate-limit policy uses (MAZ-147): a fixed window counted in the
// shared store, keyed by the policy and the client key (address group or session hash).
public static class SharedRateLimit
{
    public static RateLimitPartition<string> Partition(
        HttpContext context,
        string policy,
        string key,
        int permits,
        TimeSpan window
    ) =>
        RateLimitPartition.Get(key, partitionKey => new SharedFixedWindowLimiter(
            context.RequestServices.GetRequiredService<IRateLimitStore>(),
            context.RequestServices.GetRequiredService<TimeProvider>(),
            context
                .RequestServices.GetRequiredService<ILoggerFactory>()
                .CreateLogger(typeof(SharedRateLimit)),
            policy,
            partitionKey,
            permits,
            window
        ));
}
