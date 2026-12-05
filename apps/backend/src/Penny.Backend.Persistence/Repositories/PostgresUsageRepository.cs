using Microsoft.EntityFrameworkCore;
using Npgsql;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Quotas;
using Penny.Backend.Persistence.Schema;

namespace Penny.Backend.Persistence.Repositories;

// Usage per account (MAZ-147): receipt bytes summed from `receipts`, monthly OCR and
// embedding counts from `account_usage`.
public sealed class PostgresUsageRepository(NpgsqlDataSource source) : IUsageRepository
{
    public async Task<AccountUsageSnapshot> ReadAsync(
        string userId,
        DateOnly month,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var storage = await context
            .Receipts.Where(receipt => receipt.UserId == userId)
            .SumAsync(receipt => (long?)receipt.SizeBytes, cancellationToken);
        var metered = await context
            .AccountUsage.AsNoTracking()
            .Where(usage => usage.UserId == userId && usage.Month == month)
            .ToDictionaryAsync(
                usage => usage.Resource,
                usage => usage.Amount,
                StringComparer.Ordinal,
                cancellationToken
            );
        return new(
            storage ?? 0,
            metered.GetValueOrDefault(UsageResource.Ocr),
            metered.GetValueOrDefault(UsageResource.Embeddings)
        );
    }

    public async Task<UsageReport> ReportAsync(
        DateOnly month,
        int top,
        QuotaSettings quotas,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var accounts = await context.Users.CountAsync(
            user => user.DeletedAt == null,
            cancellationToken
        );
        var storage = await context.Receipts.SumAsync(
            receipt => (long?)receipt.SizeBytes,
            cancellationToken
        );
        var perOwner = context
            .Receipts.GroupBy(receipt => receipt.UserId)
            .Select(group => new
            {
                UserId = group.Key,
                Amount = group.Sum(receipt => receipt.SizeBytes),
            });
        var topStorage = await perOwner
            .OrderByDescending(row => row.Amount)
            .ThenBy(row => row.UserId)
            .Take(top)
            .ToListAsync(cancellationToken);
        var atStorage = quotas.ReceiptStorageBytes is { } storageLimit
            ? await perOwner.CountAsync(row => row.Amount >= storageLimit, cancellationToken)
            : 0;
        var totals = await context
            .AccountUsage.Where(usage => usage.Month == month)
            .GroupBy(usage => usage.Resource)
            .Select(group => new
            {
                Resource = group.Key,
                Amount = group.Sum(usage => usage.Amount),
            })
            .ToDictionaryAsync(
                row => row.Resource,
                row => row.Amount,
                StringComparer.Ordinal,
                cancellationToken
            );
        return new(
            accounts,
            storage ?? 0,
            totals.GetValueOrDefault(UsageResource.Ocr),
            totals.GetValueOrDefault(UsageResource.Embeddings),
            atStorage,
            await AtQuotaAsync(
                context,
                month,
                UsageResource.Ocr,
                quotas.OcrJobsPerMonth,
                cancellationToken
            ),
            await AtQuotaAsync(
                context,
                month,
                UsageResource.Embeddings,
                quotas.EmbeddingsPerMonth,
                cancellationToken
            ),
            [.. topStorage.Select(row => new UsageLeader(row.UserId, row.Amount))],
            await LeadersAsync(context, month, UsageResource.Ocr, top, cancellationToken),
            await LeadersAsync(context, month, UsageResource.Embeddings, top, cancellationToken)
        );
    }

    private static async Task<long> AtQuotaAsync(
        PennyDbContext context,
        DateOnly month,
        string resource,
        long? limit,
        CancellationToken cancellationToken
    ) =>
        limit is { } value
            ? await context.AccountUsage.CountAsync(
                usage =>
                    usage.Month == month && usage.Resource == resource && usage.Amount >= value,
                cancellationToken
            )
            : 0;

    private static async Task<List<UsageLeader>> LeadersAsync(
        PennyDbContext context,
        DateOnly month,
        string resource,
        int top,
        CancellationToken cancellationToken
    ) =>
        await context
            .AccountUsage.AsNoTracking()
            .Where(usage => usage.Month == month && usage.Resource == resource)
            .OrderByDescending(usage => usage.Amount)
            .ThenBy(usage => usage.UserId)
            .Take(top)
            .Select(usage => new UsageLeader(usage.UserId, usage.Amount))
            .ToListAsync(cancellationToken);
}
