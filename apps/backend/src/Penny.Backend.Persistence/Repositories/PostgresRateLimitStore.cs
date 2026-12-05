using Microsoft.EntityFrameworkCore;
using Npgsql;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Persistence.Schema;

namespace Penny.Backend.Persistence.Repositories;

// Shared fixed-window counters (MAZ-147). Raw SQL inventory: one `INSERT … ON CONFLICT
// DO UPDATE … RETURNING hits` per limited request, which EF cannot express. The row
// lock serializes concurrent requests for one window across every API process, and
// each one reads the count its own increment produced.
public sealed class PostgresRateLimitStore(NpgsqlDataSource source) : IRateLimitStore
{
    public async Task<long> HitAsync(
        string policy,
        string partitionHash,
        DateTimeOffset windowStart,
        DateTimeOffset expiresAt,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var hits = await context
            .Database.SqlQuery<long>(
                $"""
                INSERT INTO penny.rate_limit_windows
                    (policy, partition_hash, window_start, hits, expires_at)
                VALUES ({policy}, {partitionHash}, {windowStart}, 1, {expiresAt})
                ON CONFLICT (policy, partition_hash, window_start)
                DO UPDATE SET hits = rate_limit_windows.hits + 1
                RETURNING hits AS "Value"
                """
            )
            .ToListAsync(cancellationToken);
        return hits.Single();
    }

    public async Task<int> PurgeAsync(DateTimeOffset now, CancellationToken cancellationToken)
    {
        await using var context = PennyDbContext.Create(source);
        return await context
            .RateLimitWindows.Where(window => window.ExpiresAt <= now)
            .ExecuteDeleteAsync(cancellationToken);
    }
}
