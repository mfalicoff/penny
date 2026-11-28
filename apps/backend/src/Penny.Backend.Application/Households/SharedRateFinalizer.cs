using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Application.Rates;
using Penny.Backend.Domain.Households;
using Penny.Backend.Domain.Ledgers;

namespace Penny.Backend.Application.Households;

// Replaces the provisional rate of shared expenses with the published one (MAZ-151 phase 3,
// docs/reference/shared-expenses.md#provisional-rates). A shared expense paid in another
// currency stores the rate its creator's client sent; one dated after the latest
// publication carries the latest rate, provisionally. Personal entries are finalised by the
// apps on sync (`reconvertEntry`); shared expenses are finalised here, once the rates worker
// has a publication for their date, so every member's balance moves once and together.
//
// One pass reads candidates without locks (live, provisional, dated on or before the latest
// publication, unarchived household), looks up the published rate for each, then finalises
// each in its own transaction that locks the household row (the lock every expense writer
// takes), re-reads the expense and changes nothing unless it is still provisional with the
// same date and currencies. It then converts what was paid at the published rate, splits the
// new total like the stored split (SharedCurrency.Reconvert), writes it with the expense's
// compare-and-increment (a revision bump: an edit holding the old revision gets 409), its
// search document and an `expense.rate_published` audit row. A rate the person typed
// (`edited`) is never provisional, so nothing replaces it.
//
// Settled amounts never move: an expense with an individual payment recorded against it,
// in a month with a monthly reimbursement (`PaymentsClosed`), or in a shared trip with any
// reimbursement that isn't an individual payment (a settled trip) keeps its provisional rate
// and amounts. Those stay provisional because the rate is still the provisional one: marking
// it published would claim a publication it doesn't come from.
//
// The audit row needs a user: the actor is the member who last saved the expense (whose
// client sent the rate). No push is sent, as for other changes nobody made. Idempotent, so
// any number of processes may run it; with rates turned off it does nothing.
public sealed class SharedRateFinalizer(
    ISharedExpenseRepository expenses,
    IExchangeRateRepository rates,
    ExchangeRateSettings settings,
    TimeProvider clock
)
{
    public const string Action = "expense.rate_published";
    public const int BatchSize = 200;

    public async Task<RateFinalization> RunOnceAsync(CancellationToken cancellationToken)
    {
        if (!settings.Enabled || await rates.LatestDateAsync(cancellationToken) is not { } latest)
            return new(0, 0, 0);
        var resolver = new RateResolver(rates, enabled: true, cancellationToken);
        int finalized = 0,
            kept = 0,
            skipped = 0;
        string? after = null;
        while (true)
        {
            var batch = await expenses.ProvisionalExpensesAsync(
                latest,
                after,
                BatchSize,
                cancellationToken
            );
            foreach (var candidate in batch)
            {
                var quote = await resolver.RateAsync(
                    candidate.Date,
                    candidate.OriginalCurrency,
                    candidate.HouseholdCurrency
                );
                // Still provisional (a date after every publication) or not quoted: a later
                // pass tries again.
                if (quote is not { Publication.Provisional: false })
                {
                    skipped++;
                    continue;
                }
                var outcome = await expenses.WriteAsync(
                    store => FinalizeAsync(store, candidate, quote),
                    cancellationToken
                );
                if (outcome == Outcome.Finalized)
                    finalized++;
                else if (outcome == Outcome.Kept)
                    kept++;
                else
                    skipped++;
            }
            if (batch.Count < BatchSize)
                break;
            after = batch[^1].Id;
        }
        return new(finalized, kept, skipped);
    }

    private enum Outcome
    {
        Finalized,
        Kept,
        Skipped,
    }

    private async Task<Outcome> FinalizeAsync(
        ISharedExpenseTransaction store,
        ProvisionalExpense candidate,
        HomeRate quote
    )
    {
        if (!await store.LockAsync(candidate.HouseholdId))
            return Outcome.Skipped;
        var household = await store.FindAsync(candidate.HouseholdId, includeArchived: false);
        var stored = await store.FindExpenseAsync(candidate.HouseholdId, candidate.Id);
        // Changed since the candidate was read (edited, moved, deleted or finalised by
        // another process): the next pass sees it as it is now.
        if (
            household is null
            || stored is not { Foreign: { RateStatus: Currencies.Provisional } foreign }
            || stored.Date != candidate.Date
            || !string.Equals(
                foreign.OriginalCurrency,
                candidate.OriginalCurrency,
                StringComparison.Ordinal
            )
            || !string.Equals(
                household.Currency,
                candidate.HouseholdCurrency,
                StringComparison.Ordinal
            )
        )
            return Outcome.Skipped;
        if (
            stored.Payments.Count > 0
            || stored.PaymentsClosed
            || (household.Trip is not null && await store.HasSettlementAsync(household.Id))
        )
            return Outcome.Kept;
        var published = new ForeignAmount(
            foreign.OriginalAmount,
            foreign.OriginalCurrency,
            quote.Rate,
            Currencies.Published,
            quote.Publication.Date
        );
        long total;
        IReadOnlyList<SplitShare> splits;
        try
        {
            (total, splits) = SharedCurrency.Reconvert(
                foreign,
                household.Currency,
                quote.Rate,
                stored.SplitMode,
                stored.TotalCents,
                stored.Splits
            );
        }
        catch (ArgumentException)
        {
            // A conversion no expense may hold (rounds to nothing, or too large): kept.
            return Outcome.Kept;
        }
        if (SharedCurrency.ExpenseProblem(total, published, household.Currency) is not null)
            return Outcome.Kept;
        var actorId = stored.UpdatedBy;
        var now = MembershipDates.Truncate(clock.GetUtcNow());
        var before = ExpenseView.From(stored, actorId);
        var record = new ExpenseRecord(
            stored.HouseholdId,
            stored.Title,
            total,
            stored.Date,
            stored.PayerId,
            stored.SplitMode,
            stored.Category,
            stored.Note,
            stored.AccountId,
            stored.Receipt?.Id,
            splits,
            stored.RecurringId,
            published
        );
        if (
            !await store.UpdateExpenseAsync(
                stored.HouseholdId,
                stored.Id,
                stored.Revision,
                record,
                actorId,
                now
            )
        )
            return Outcome.Skipped;
        var after = await SharedExpenseService.ViewAsync(
            store,
            stored.HouseholdId,
            stored.Id,
            actorId
        );
        await store.IndexExpenseAsync(stored.Id);
        await SharedExpenseService.AuditAsync(
            store,
            stored.HouseholdId,
            actorId,
            Action,
            before.ForAudit(),
            after.ForAudit(),
            stored.Id,
            null,
            now
        );
        return Outcome.Finalized;
    }
}
