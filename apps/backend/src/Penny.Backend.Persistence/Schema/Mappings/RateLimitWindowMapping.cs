using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using Penny.Backend.Persistence.Schema.Entities;

namespace Penny.Backend.Persistence.Schema.Mappings;

internal sealed class RateLimitWindowMapping : IEntityTypeConfiguration<RateLimitWindow>
{
    public void Configure(EntityTypeBuilder<RateLimitWindow> builder)
    {
        builder.ToTable("rate_limit_windows", table =>
        {
            table.HasCheckConstraint(
                "ck_rate_limit_windows_policy",
                "policy ~ '^[a-z][a-z-]{0,39}$'"
            );
            table.HasCheckConstraint(
                "ck_rate_limit_windows_partition_hash",
                "partition_hash ~ '^[0-9a-f]{64}$'"
            );
            table.HasCheckConstraint("ck_rate_limit_windows_hits", "hits >= 1");
            table.HasCheckConstraint("ck_rate_limit_windows_expiry", "expires_at > window_start");
        });
        builder.HasKey(window => new
        {
            window.Policy,
            window.PartitionHash,
            window.WindowStart,
        });
        builder.HasIndex(window => window.ExpiresAt);
    }
}
