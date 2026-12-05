namespace Penny.Backend.Persistence.Schema.Entities;

// One fixed rate-limit window (MAZ-147): how many requests one client (or session, or the
// whole server) made under one policy since `WindowStart`. Shared by every API process,
// so a limit holds however many containers serve. `PartitionHash` is SHA-256 of the
// policy and the client key, never an address or a token. Rows past `ExpiresAt` are
// deleted by `RateLimitCleanupWorker`.
public sealed class RateLimitWindow
{
    public required string Policy { get; set; }
    public required string PartitionHash { get; set; }
    public DateTimeOffset WindowStart { get; set; }
    public long Hits { get; set; }
    public DateTimeOffset ExpiresAt { get; set; }
}
