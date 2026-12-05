namespace Penny.Backend.Application.RateLimits;

public sealed record SharedHit(long Hits, TimeSpan RetryAfter);
