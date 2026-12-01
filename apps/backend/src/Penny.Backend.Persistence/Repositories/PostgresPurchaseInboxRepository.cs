using System.Security.Cryptography;
using Microsoft.EntityFrameworkCore;
using Npgsql;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Purchases;
using Penny.Backend.Persistence.Schema;
using Penny.Backend.Persistence.Schema.Entities;

namespace Penny.Backend.Persistence.Repositories;

// Captured purchases in the owner-only Inbox (MAZ-291). Each state change is one
// conditional UPDATE, so two devices triaging the same item at once cannot both win:
// the second sees the first one's outcome. Captures and splits (MAZ-297) lock the owner's
// `users` row first, so a capture that may merge sees every item stored before it.
public sealed class PostgresPurchaseInboxRepository(NpgsqlDataSource source)
    : IPurchaseInboxRepository
{
    private const string ToReview = "to_review";
    private const string Done = "done";

    public async Task<PurchaseCreateResult> CreateAsync(
        string userId,
        PurchaseCapture capture,
        DateTimeOffset now,
        DateTimeOffset doneBefore,
        int maxToReview,
        CancellationToken cancellationToken
    )
    {
        await using (var lookup = PennyDbContext.Create(source))
        {
            if (
                await ByKeyAsync(lookup, userId, capture.IdempotencyKey, cancellationToken) is
                { } existing
            )
                return new(existing, false);
        }
        try
        {
            return await StoreAsync(
                userId,
                capture,
                now,
                doneBefore,
                maxToReview,
                cancellationToken
            );
        }
        catch (DbUpdateException error)
            when (error.InnerException
                    is PostgresException { SqlState: PostgresErrorCodes.UniqueViolation }
            )
        {
            // The same capture was uploaded twice at once; the other copy was stored.
            await using var retry = PennyDbContext.Create(source);
            var stored = await ByKeyAsync(retry, userId, capture.IdempotencyKey, cancellationToken)
                ?? throw new InvalidOperationException("The concurrent capture disappeared.");
            return new(stored, false);
        }
    }

    // The lookup and the write happen under the owner's lock, so two captures of one
    // purchase arriving at once see each other and merge.
    private async Task<PurchaseCreateResult> StoreAsync(
        string userId,
        PurchaseCapture capture,
        DateTimeOffset now,
        DateTimeOffset doneBefore,
        int maxToReview,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        await using var transaction = await context.Database.BeginTransactionAsync(
            cancellationToken
        );
        await LockOwnerAsync(context, userId, cancellationToken);
        if (
            await ByKeyAsync(context, userId, capture.IdempotencyKey, cancellationToken) is
            { } existing
        )
            return new(existing, false);
        await context
            .CapturedPurchases.Where(item =>
                item.UserId == userId && item.Status == Done && item.ResolvedAt < doneBefore
            )
            .ExecuteDeleteAsync(cancellationToken);

        var added = new CapturedPurchaseSource
        {
            UserId = userId,
            IdempotencyKey = capture.IdempotencyKey,
            PurchaseId = "",
            Source = capture.Source,
            SourceApp = capture.SourceApp,
            Merchant = capture.Merchant,
            Card = capture.Card,
            CapturedAt = capture.CapturedAt,
        };
        var candidates = await context
            .CapturedPurchases.Include(item => item.Sources)
            .Where(item =>
                item.UserId == userId
                && item.Status == ToReview
                && !item.Split
                && item.Amount == capture.Amount
                && item.Currency == capture.Currency
            )
            .ToListAsync(cancellationToken);
        var candidate = PurchaseMerging.Candidate(capture, candidates.Select(Of));
        CapturedPurchase row;
        if (candidate is not null)
        {
            // Another source of a purchase already waiting: no new item, so never refused.
            row = candidates.Single(item => item.Id == candidate.Id);
            (row.Merchant, row.Card, row.CapturedAt) = PurchaseMerging.Merge(candidate, capture);
        }
        else
        {
            var waiting = await context.CapturedPurchases.CountAsync(
                item => item.UserId == userId && item.Status == ToReview,
                cancellationToken
            );
            if (waiting >= maxToReview)
                return new(null, false);
            row = new CapturedPurchase
            {
                Id = NewId(),
                UserId = userId,
                Merchant = capture.Merchant,
                Amount = capture.Amount,
                Currency = capture.Currency,
                Card = capture.Card,
                CapturedAt = capture.CapturedAt,
                CreatedAt = now,
                Status = ToReview,
            };
            context.CapturedPurchases.Add(row);
        }
        added.PurchaseId = row.Id;
        // Fix-up puts it in `row.Sources` too.
        context.CapturedPurchaseSources.Add(added);
        await context.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
        return new(Of(row), true);
    }

    public async Task<IReadOnlyList<StoredPurchase>> ListAsync(
        string userId,
        bool done,
        DateTimeOffset doneSince,
        string? before,
        int limit,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var items = context.CapturedPurchases.AsNoTracking().Where(item => item.UserId == userId);
        items = done
            ? items.Where(item => item.Status == Done && item.ResolvedAt > doneSince)
            : items.Where(item => item.Status == ToReview);
        if (before is not null)
        {
            var cursor = await context
                .CapturedPurchases.AsNoTracking()
                .Where(item => item.UserId == userId && item.Id == before)
                .Select(item => new { item.CapturedAt, item.Id })
                .SingleOrDefaultAsync(cancellationToken);
            if (cursor is null)
                return [];
            items = items.Where(item =>
                item.CapturedAt < cursor.CapturedAt
                || (item.CapturedAt == cursor.CapturedAt && string.Compare(item.Id, cursor.Id) < 0)
            );
        }
        var rows = await items
            .OrderByDescending(item => item.CapturedAt)
            .ThenByDescending(item => item.Id)
            .Take(limit)
            .Include(item => item.Sources)
            .AsSplitQuery()
            .ToListAsync(cancellationToken);
        return [.. rows.Select(Of)];
    }

    public async Task<StoredPurchase?> FindAsync(
        string userId,
        string id,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        return await FindAsync(context, userId, id, cancellationToken);
    }

    public async Task<StoredPurchase?> ResolveAsync(
        string userId,
        string id,
        PurchaseResolution resolution,
        DateTimeOffset now,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        await context
            .CapturedPurchases.Where(item =>
                item.UserId == userId && item.Id == id && item.Status == ToReview
            )
            .ExecuteUpdateAsync(
                update =>
                    update
                        .SetProperty(item => item.Status, Done)
                        .SetProperty(item => item.Outcome, resolution.Outcome)
                        .SetProperty(item => item.EntryId, resolution.EntryId)
                        .SetProperty(item => item.HouseholdId, resolution.HouseholdId)
                        .SetProperty(item => item.ResolvedAt, now),
                cancellationToken
            );
        return await FindAsync(context, userId, id, cancellationToken);
    }

    public async Task<IReadOnlyList<StoredPurchase>?> SplitAsync(
        string userId,
        string id,
        DateTimeOffset now,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        await using var transaction = await context.Database.BeginTransactionAsync(
            cancellationToken
        );
        // The owner's lock first, so a capture merging into this item waits for the split.
        await LockOwnerAsync(context, userId, cancellationToken);
        var row = await context.CapturedPurchases.SingleOrDefaultAsync(
            item => item.UserId == userId && item.Id == id,
            cancellationToken
        );
        if (row is null)
            return null;
        var sources = Ordered(
            await context
                .CapturedPurchaseSources.AsNoTracking()
                .Where(item => item.PurchaseId == id)
                .ToListAsync(cancellationToken)
        );
        if (row.Status != ToReview || sources.Count < 2)
            return [Of(row, sources)];

        // The original keeps its oldest source; every other source becomes its own item.
        var oldest = sources[0];
        row.Merchant = oldest.Merchant;
        row.Card = oldest.Card;
        row.CapturedAt = oldest.CapturedAt;
        row.Split = true;
        var items = new List<StoredPurchase>();
        var moves = new List<(CapturedPurchaseSource Source, CapturedPurchase Item)>();
        foreach (var moved in sources.Skip(1))
        {
            var item = new CapturedPurchase
            {
                Id = NewId(),
                UserId = userId,
                Merchant = moved.Merchant,
                Amount = row.Amount,
                Currency = row.Currency,
                Card = moved.Card,
                CapturedAt = moved.CapturedAt,
                CreatedAt = now,
                Status = ToReview,
                Split = true,
            };
            context.CapturedPurchases.Add(item);
            moves.Add((moved, item));
        }
        await context.SaveChangesAsync(cancellationToken);
        foreach (var (moved, item) in moves)
        {
            await context
                .CapturedPurchaseSources.Where(capture =>
                    capture.UserId == userId && capture.IdempotencyKey == moved.IdempotencyKey
                )
                .ExecuteUpdateAsync(
                    update => update.SetProperty(capture => capture.PurchaseId, item.Id),
                    cancellationToken
                );
            items.Add(Of(item, [moved]));
        }
        await transaction.CommitAsync(cancellationToken);
        return [Of(row, [oldest]), .. items];
    }

    public async Task<StoredPurchase?> ReopenAsync(
        string userId,
        string id,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        await context
            .CapturedPurchases.Where(item =>
                item.UserId == userId && item.Id == id && item.Status == Done
            )
            .ExecuteUpdateAsync(
                update =>
                    update
                        .SetProperty(item => item.Status, ToReview)
                        .SetProperty(item => item.Outcome, (string?)null)
                        .SetProperty(item => item.EntryId, (string?)null)
                        .SetProperty(item => item.HouseholdId, (string?)null)
                        .SetProperty(item => item.ResolvedAt, (DateTimeOffset?)null),
                cancellationToken
            );
        return await FindAsync(context, userId, id, cancellationToken);
    }

    public async Task<IReadOnlyList<StoredCardAccount>> CardsAsync(
        string userId,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var rows = await context
            .CardAccounts.AsNoTracking()
            .Where(card => card.UserId == userId)
            .ToListAsync(cancellationToken);
        return
        [
            .. rows.OrderBy(card => card.Card, StringComparer.OrdinalIgnoreCase)
                .Select(card => new StoredCardAccount(card.Card, card.AccountId)),
        ];
    }

    public async Task ReplaceCardsAsync(
        string userId,
        IReadOnlyList<StoredCardAccount> cards,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        await using var transaction = await context.Database.BeginTransactionAsync(
            cancellationToken
        );
        await context
            .CardAccounts.Where(card => card.UserId == userId)
            .ExecuteDeleteAsync(cancellationToken);
        context.CardAccounts.AddRange(
            cards.Select(card => new CardAccount
            {
                UserId = userId,
                Card = card.Card,
                AccountId = card.AccountId,
            })
        );
        await context.SaveChangesAsync(cancellationToken);
        await transaction.CommitAsync(cancellationToken);
    }

    // Rewrites the owner's email with its own value: a row lock, no raw SQL.
    private static Task LockOwnerAsync(
        PennyDbContext context,
        string userId,
        CancellationToken cancellationToken
    ) =>
        context
            .Users.Where(user => user.Id == userId)
            .ExecuteUpdateAsync(
                set => set.SetProperty(user => user.Email, user => user.Email),
                cancellationToken
            );

    private static async Task<StoredPurchase?> FindAsync(
        PennyDbContext context,
        string userId,
        string id,
        CancellationToken cancellationToken
    )
    {
        var row = await context
            .CapturedPurchases.AsNoTracking()
            .Include(item => item.Sources)
            .SingleOrDefaultAsync(
                item => item.UserId == userId && item.Id == id,
                cancellationToken
            );
        return row is null ? null : Of(row);
    }

    // The item that has this key as one of its sources.
    private static async Task<StoredPurchase?> ByKeyAsync(
        PennyDbContext context,
        string userId,
        string key,
        CancellationToken cancellationToken
    )
    {
        var purchaseId = await context
            .CapturedPurchaseSources.AsNoTracking()
            .Where(item => item.UserId == userId && item.IdempotencyKey == key)
            .Select(item => item.PurchaseId)
            .SingleOrDefaultAsync(cancellationToken);
        return purchaseId is null
            ? null
            : await FindAsync(context, userId, purchaseId, cancellationToken);
    }

    private static string NewId() => RandomNumberGenerator.GetHexString(32, lowercase: true);

    // Oldest capture first; the key breaks ties.
    private static List<CapturedPurchaseSource> Ordered(
        IEnumerable<CapturedPurchaseSource> sources
    ) =>
        [
            .. sources
                .OrderBy(item => item.CapturedAt)
                .ThenBy(item => item.IdempotencyKey, StringComparer.Ordinal),
        ];

    private static StoredPurchase Of(CapturedPurchase row) => Of(row, row.Sources);

    private static StoredPurchase Of(
        CapturedPurchase row,
        IEnumerable<CapturedPurchaseSource> sources
    ) =>
        new(
            row.Id,
            row.Merchant,
            row.Amount,
            row.Currency,
            row.Card,
            row.CapturedAt,
            row.CreatedAt,
            row.Status,
            row.Outcome,
            row.EntryId,
            row.HouseholdId,
            row.ResolvedAt,
            [
                .. Ordered(sources)
                    .Select(item => new StoredPurchaseSource(
                        item.IdempotencyKey,
                        item.Source,
                        item.SourceApp,
                        item.Merchant,
                        item.Card,
                        item.CapturedAt
                    )),
            ]
        );
}
