using Microsoft.EntityFrameworkCore;
using Npgsql;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Persistence.Receipts;
using Penny.Backend.Persistence.Schema;
using Penny.Backend.Persistence.Schema.Entities;
using Penny.Backend.Persistence.Search;

namespace Penny.Backend.Persistence.Repositories;

public sealed class PostgresReceiptRepository(NpgsqlDataSource source, ReceiptFileStore files)
    : IReceiptRepository
{
    public async Task<StoredReceipt?> ReadAsync(
        string userId,
        string receiptId,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        return await OpenAsync(
            await context
                .Receipts.AsNoTracking()
                .SingleOrDefaultAsync(
                    receipt => receipt.UserId == userId && receipt.Id == receiptId,
                    cancellationToken
                ),
            cancellationToken
        );
    }

    // One statement decides access, so a membership change that commits before the
    // read is always honoured.
    public async Task<StoredReceipt?> ReadVisibleAsync(
        string userId,
        string receiptId,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        var row = await context
            .Receipts.AsNoTracking()
            .Where(receipt => receipt.Id == receiptId)
            .Where(ReceiptAccess.Readable(context, userId))
            .SingleOrDefaultAsync(cancellationToken);
        return await OpenAsync(row, cancellationToken);
    }

    // File first (temp, fsync, no-overwrite rename), then the row, so a row never
    // lacks its file. The file is removed only when PostgreSQL definitely rejected the
    // insert; after an ambiguous failure (connection lost, possibly after commit) it
    // stays, and `receipts-sweep` removes it later if no row references it.
    //
    // With a storage quota (MAZ-147) the insert runs under the owner's `users` row lock
    // after summing their receipts, so concurrent uploads can't overshoot it together;
    // an upload over the quota inserts nothing, removes its file and returns false.
    public async Task<bool> CreateAsync(
        string userId,
        StoredReceipt receipt,
        DateTimeOffset createdAt,
        long? storageLimitBytes,
        CancellationToken cancellationToken
    )
    {
        var encrypted = files.Encrypt(
            userId,
            receipt.Id,
            receipt.Name,
            receipt.Mime,
            receipt.Data,
            createdAt
        );
        await files.WriteAsync(encrypted, cancellationToken);
        try
        {
            await using var context = PennyDbContext.Create(source);
            await using var transaction = await context.Database.BeginTransactionAsync(
                CancellationToken.None
            );
            if (storageLimitBytes is { } limit)
            {
                await context
                    .Users.Where(user => user.Id == userId)
                    .ExecuteUpdateAsync(
                        set => set.SetProperty(user => user.Email, user => user.Email),
                        CancellationToken.None
                    );
                var used = await context
                    .Receipts.Where(stored => stored.UserId == userId)
                    .SumAsync(stored => (long?)stored.SizeBytes, CancellationToken.None);
                if ((used ?? 0) + encrypted.Row.SizeBytes > limit)
                {
                    await transaction.RollbackAsync(CancellationToken.None);
                    files.Delete(encrypted.Row.StoragePath);
                    return false;
                }
            }
            context.Receipts.Add(encrypted.Row);
            // MAZ-125: text extraction is queued in the same insert and runs after the
            // commit in the background; the upload never waits for it.
            context.ReceiptTexts.Add(ReceiptTextIndex.Pending(encrypted.Row.Id));
            // Not cancellable: once the file is in place, the outcome must be known.
            await context.SaveChangesAsync(CancellationToken.None);
            await transaction.CommitAsync(CancellationToken.None);
            return true;
        }
        catch (Exception error)
            when (error is PostgresException
                || error is DbUpdateException { InnerException: PostgresException }
            )
        {
            files.Delete(encrypted.Row.StoragePath);
            throw;
        }
    }

    public async Task<IReadOnlyList<string>> ListOwnedAsync(
        string userId,
        CancellationToken cancellationToken
    )
    {
        await using var context = PennyDbContext.Create(source);
        return await context
            .Receipts.AsNoTracking()
            .Where(receipt => receipt.UserId == userId)
            .OrderBy(receipt => receipt.CreatedAt)
            .ThenBy(receipt => receipt.Id)
            .Select(receipt => receipt.Id)
            .ToListAsync(cancellationToken);
    }

    public async Task<IReadOnlyDictionary<string, StoredReceiptInfo>> DescribeAsync(
        string userId,
        IReadOnlyCollection<string> receiptIds,
        CancellationToken cancellationToken
    )
    {
        if (receiptIds.Count == 0)
            return new Dictionary<string, StoredReceiptInfo>(StringComparer.Ordinal);
        await using var context = PennyDbContext.Create(source);
        var rows = await context
            .Receipts.AsNoTracking()
            .Where(receipt => receipt.UserId == userId && receiptIds.Contains(receipt.Id))
            .ToListAsync(cancellationToken);
        // Filenames are encrypted at rest; only the name is opened, never the file.
        return rows.ToDictionary(
            row => row.Id,
            row => new StoredReceiptInfo(row.Id, files.ReadName(row), row.Mime),
            StringComparer.Ordinal
        );
    }

    public Task<long> DeleteUnlinkedAsync(
        DateTimeOffset createdBefore,
        CancellationToken cancellationToken
    ) =>
        UnlinkedReceipts.RemoveAsync(
            source,
            files,
            createdBefore,
            dryRun: false,
            cancellationToken
        );

    private async Task<StoredReceipt?> OpenAsync(
        Receipt? row,
        CancellationToken cancellationToken
    ) =>
        row is null
            ? null
            : new(
                row.Id,
                files.ReadName(row),
                row.Mime,
                await files.ReadContentAsync(row, cancellationToken)
            );
}
