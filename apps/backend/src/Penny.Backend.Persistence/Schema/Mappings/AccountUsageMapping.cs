using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using Penny.Backend.Persistence.Schema.Entities;

namespace Penny.Backend.Persistence.Schema.Mappings;

internal sealed class AccountUsageMapping : IEntityTypeConfiguration<AccountUsage>
{
    public void Configure(EntityTypeBuilder<AccountUsage> builder)
    {
        builder.ToTable("account_usage", table =>
        {
            table.HasCheckConstraint(
                "ck_account_usage_resource",
                Checks.In("resource", "('ocr','embeddings')")
            );
            table.HasCheckConstraint("ck_account_usage_month", "EXTRACT(DAY FROM month) = 1");
            table.HasCheckConstraint("ck_account_usage_amount", "amount >= 0");
        });
        builder.HasKey(usage => new
        {
            usage.UserId,
            usage.Month,
            usage.Resource,
        });
        // Usage goes with the account (deletion removes every personal row).
        builder
            .HasOne<User>()
            .WithMany()
            .HasForeignKey(usage => usage.UserId)
            .OnDelete(DeleteBehavior.Cascade);
        // The dashboards' top accounts per month and resource.
        builder.HasIndex(usage => new
        {
            usage.Month,
            usage.Resource,
            usage.Amount,
        });
    }
}
