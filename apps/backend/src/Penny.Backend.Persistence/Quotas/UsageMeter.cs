using Microsoft.EntityFrameworkCore;
using Penny.Backend.Application.Quotas;
using Penny.Backend.Persistence.Schema;

namespace Penny.Backend.Persistence.Quotas;

// Adds metered work to `account_usage` (MAZ-147) and filters work owed to accounts that
// reached a monthly quota. Raw SQL inventory: the counter is one `INSERT … ON CONFLICT
// DO UPDATE` per pass, which EF cannot express, so concurrent workers never lose an
// increment or collide on the first row of a month.
internal static class UsageMeter
{
    public static async Task AddAsync(
        PennyDbContext context,
        string resource,
        DateOnly month,
        IEnumerable<string> owners,
        CancellationToken cancellationToken
    )
    {
        var counts = owners
            .GroupBy(owner => owner, StringComparer.Ordinal)
            .Select(group => (UserId: group.Key, Amount: (long)group.Count()))
            .ToList();
        if (counts.Count == 0)
            return;
        string[] users = [.. counts.Select(count => count.UserId)];
        long[] amounts = [.. counts.Select(count => count.Amount)];
        await context.Database.ExecuteSqlAsync(
            $"""
            INSERT INTO penny.account_usage (user_id, month, resource, amount)
            SELECT counted.user_id, {month}, {resource}, counted.amount
            FROM unnest({users}::text[], {amounts}::bigint[]) AS counted(user_id, amount)
            WHERE EXISTS (SELECT 1 FROM penny.users WHERE users.id = counted.user_id)
            ON CONFLICT (user_id, month, resource)
            DO UPDATE SET amount = account_usage.amount + EXCLUDED.amount
            """,
            cancellationToken
        );
    }

    // The month at which `resource` is limited for every account, or null when unlimited.
    public static long? Limit(QuotaSettings? quotas, string resource) =>
        resource switch
        {
            UsageResource.Ocr => quotas?.OcrJobsPerMonth,
            UsageResource.Embeddings => quotas?.EmbeddingsPerMonth,
            _ => null,
        };
}
