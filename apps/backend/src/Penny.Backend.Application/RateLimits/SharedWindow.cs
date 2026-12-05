using System.Security.Cryptography;
using System.Text;
using Penny.Backend.Application.Abstractions.Persistence;

namespace Penny.Backend.Application.RateLimits;

// Fixed windows counted in the shared store (MAZ-147). Windows are aligned to the Unix
// epoch, so every process agrees on when one starts. The stored partition is SHA-256
// of the policy and the client key: addresses and session hashes never reach the table.
public static class SharedWindow
{
    public static DateTimeOffset Start(DateTimeOffset now, TimeSpan window)
    {
        var ticks = now.UtcTicks - DateTimeOffset.UnixEpoch.UtcTicks;
        return DateTimeOffset.UnixEpoch.AddTicks(ticks - ticks % window.Ticks);
    }

    public static string PartitionHash(string policy, string key) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes($"{policy}\n{key}")));

    // Counts one request and returns the window's count including it, and the time left
    // until the window ends (the Retry-After of a refusal).
    public static async Task<SharedHit> HitAsync(
        IRateLimitStore store,
        string policy,
        string key,
        TimeSpan window,
        DateTimeOffset now,
        CancellationToken cancellationToken
    )
    {
        var start = Start(now, window);
        var end = start + window;
        var hits = await store.HitAsync(
            policy,
            PartitionHash(policy, key),
            start,
            end,
            cancellationToken
        );
        return new(hits, end - now);
    }
}
