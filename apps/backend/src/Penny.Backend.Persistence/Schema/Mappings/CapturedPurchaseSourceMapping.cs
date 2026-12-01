using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Metadata.Builders;
using Penny.Backend.Persistence.Schema.Entities;

namespace Penny.Backend.Persistence.Schema.Mappings;

internal sealed class CapturedPurchaseSourceMapping
    : IEntityTypeConfiguration<CapturedPurchaseSource>
{
    public void Configure(EntityTypeBuilder<CapturedPurchaseSource> builder)
    {
        builder.ToTable("captured_purchase_sources", table =>
        {
            table.HasCheckConstraint(
                "ck_captured_purchase_sources_source",
                Checks.In("source", "('apple_pay','wallet','wealthsimple','other')")
            );
            table.HasCheckConstraint(
                "ck_captured_purchase_sources_source_app",
                "source_app IS NULL OR (source = 'other' AND "
                    + Checks.Length("source_app", 1, 30)
                    + ")"
            );
            table.HasCheckConstraint(
                "ck_captured_purchase_sources_idempotency_key",
                Checks.Length("idempotency_key", 1, 64)
            );
            table.HasCheckConstraint(
                "ck_captured_purchase_sources_merchant",
                Checks.Length("merchant", 1, 100)
            );
            table.HasCheckConstraint(
                "ck_captured_purchase_sources_card",
                "card IS NULL OR " + Checks.Length("card", 1, 50)
            );
        });
        // A key is stored once per user, so a retried upload finds the item it joined.
        builder.HasKey(source => new { source.UserId, source.IdempotencyKey });
        builder.HasIndex(source => source.PurchaseId);
        builder.HasOne<User>().WithMany().HasForeignKey(source => source.UserId);
    }
}
