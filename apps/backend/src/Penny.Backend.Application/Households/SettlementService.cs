using System.Text.Json;
using Penny.Backend.Application.Abstractions.Persistence;
using Penny.Backend.Domain.Errors;
using Penny.Backend.Domain.Households;

namespace Penny.Backend.Application.Households;

// Month recaps, whole-trip settlement, reimbursements and audit reads. Messages,
// failure kinds and the order of checks are part of the client contract; see
// docs/reference/settlement.md. A household settles month by month; a shared trip
// settles as a whole (`TripSettlement`), also through the month endpoints older apps
// call. A reimbursement runs in one transaction that first locks the household row
// (the lock every expense, payment and membership writer takes), re-checks access,
// recomputes the suggestions under the lock and writes the reimbursement, its audit
// row and push outbox rows before commit, so a repeated or concurrent submission can
// never settle a month or a trip twice.
public sealed class SettlementService(
    ISharedExpenseRepository expenses,
    HomeAmounts homes,
    TimeProvider clock
)
{
    public const string MonthNotFound = "Month not found.";
    public const string TripNotFound = HouseholdService.TripNotFound;
    public const string SameMember = "Choose two different members.";
    public const string NotInvolved = "Only people involved can record a reimbursement.";
    public const string MonthOpen = "Record reimbursements on the last day of the month or later.";
    public const string NotSuggested = "This is no longer the full suggested reimbursement.";

    // The household audit returns at most this many events (an expense's
    // history is not limited).
    public const int AuditLimit = 500;

    // GET /api/households/{id}/months/{month}: current and former members, also after
    // archiving. A former member sees months up to the one they left in, only the
    // expenses they have a share in, and reimbursements recorded before they left or
    // involving them; balances, suggestions and overdue months use the same rows. On a
    // shared trip the month's expenses and reimbursements come with the whole trip's
    // balances, suggestions and overdue state, and no overdue months.
    public async Task<MonthRecapView> MonthAsync(
        string householdId,
        string userId,
        string month,
        CancellationToken cancellationToken
    )
    {
        var now = clock.GetUtcNow();
        var (recap, currencies) = await expenses.ReadAsync(
            async store =>
            {
                var membership = await SharedExpenseService.HistoricalMemberAsync(
                    store,
                    householdId,
                    userId
                );
                if (!ExpenseReader.IsMonth(month))
                    throw new BackendFailure(
                        FailureKind.Invalid,
                        ErrorCodes.HouseholdInvalidData,
                        HouseholdService.InvalidData
                    );
                var former = membership.LeftAt is { } leftAt
                    ? new FormerMember(userId, leftAt)
                    : null;
                var leftMonth = former is null ? null : MonthlySettlement.MonthOf(former.LeftAt);
                if (leftMonth is not null && string.CompareOrdinal(month, leftMonth) > 0)
                    throw new BackendFailure(
                        FailureKind.NotFound,
                        ErrorCodes.SettlementMonthNotFound,
                        MonthNotFound
                    );
                var trip = (await store.FindAsync(householdId, includeArchived: true))?.Trip;
                var visible = (await store.ListExpensesAsync(householdId, month))
                    .Where(expense => SharedExpenseService.CanSee(membership, expense, userId))
                    .Select(expense => ExpenseView.From(expense, userId))
                    .ToList();
                var reimbursements = await VisibleReimbursementsAsync(
                    store,
                    householdId,
                    month,
                    former
                );
                var contributions = await ContributionsAsync(store, householdId, former);
                if (trip is not null)
                {
                    var settlement = Trip(trip, reimbursements, contributions, now);
                    return (
                        new MonthRecapView(
                            month,
                            visible,
                            reimbursements,
                            settlement.Balances,
                            settlement.Suggestions,
                            settlement.Overdue,
                            []
                        ),
                        await SharedExpenseService.CurrenciesAsync(store, householdId, userId)
                    );
                }
                var balances = MonthlySettlement.Balances(month, contributions);
                var suggestions = MonthlySettlement.Suggest(balances);
                var currentMonth = MonthlySettlement.MonthOf(now);
                // Every month with a non-zero balance has suggestions (balances net to
                // zero), so overdue months are the earlier unsettled ones.
                var overdueMonths = MonthlySettlement
                    .UnsettledMonths(contributions)
                    .Where(other =>
                        string.CompareOrdinal(other, currentMonth) < 0
                        && (leftMonth is null || string.CompareOrdinal(other, leftMonth) <= 0)
                    )
                    .ToList();
                return (
                    new MonthRecapView(
                        month,
                        visible,
                        reimbursements,
                        balances,
                        suggestions,
                        MonthlySettlement.IsOverdue(month, currentMonth, suggestions.Count > 0),
                        overdueMonths
                    ),
                    await SharedExpenseService.CurrenciesAsync(store, householdId, userId)
                );
            },
            cancellationToken
        );
        // The month's expenses in the viewer's home currency too (contract 2.6.0).
        return recap with
        {
            Expenses = await homes.ExpensesAsync(
                recap.Expenses,
                currencies.Household,
                currencies.Home,
                userId,
                cancellationToken
            ),
        };
    }

    // GET /api/households/{id}/trip-settlement (contract 2.7.0): a shared trip settles
    // as a whole. Current and former members, also after archiving; a former member
    // sees the rows the month recap would give them, without the month limit.
    public Task<TripSettlementView> TripAsync(
        string householdId,
        string userId,
        CancellationToken cancellationToken
    )
    {
        var now = clock.GetUtcNow();
        return expenses.ReadAsync(
            async store =>
            {
                var membership = await SharedExpenseService.HistoricalMemberAsync(
                    store,
                    householdId,
                    userId
                );
                var trip = (await store.FindAsync(householdId, includeArchived: true))?.Trip
                    ?? throw TripMissing();
                var former = membership.LeftAt is { } leftAt
                    ? new FormerMember(userId, leftAt)
                    : null;
                return Trip(
                    trip,
                    await VisibleReimbursementsAsync(store, householdId, null, former),
                    await ContributionsAsync(store, householdId, former),
                    now
                );
            },
            cancellationToken
        );
    }

    // POST /api/households/{id}/months/{month}/reimbursements: one of the two members
    // records a full suggested transfer, on the month's last UTC day or later. On a
    // shared trip the transfer is a whole-trip suggestion and there is no cutoff; the
    // path month is stored. The suggestion is recomputed under the household lock, so
    // a duplicate (or a payment, expense edit or other reimbursement that committed
    // first) gets 409.
    public async Task<ReimbursementView> ReimburseAsync(
        string householdId,
        string actorId,
        string month,
        JsonElement? body,
        CancellationToken cancellationToken
    )
    {
        var request = ExpenseReader.ReadReimbursement(body);
        var now = Now();
        return await expenses.WriteAsync(
            async store =>
            {
                var household = await SharedExpenseService.RequireMemberAsync(
                    store,
                    householdId,
                    actorId
                );
                if (!ExpenseReader.IsMonth(month) || request is null)
                    throw Invalid();
                RequireInvolved(request, actorId);
                if (
                    household.Trip is null
                    && !MonthlySettlement.CanRecord(month, DateOnly.FromDateTime(now.UtcDateTime))
                )
                    throw new BackendFailure(
                        FailureKind.Conflict,
                        ErrorCodes.SettlementMonthOpen,
                        MonthOpen
                    );
                var contributions = await store.BalancesAsync(householdId);
                RequireSuggested(
                    request,
                    MonthlySettlement.Suggest(
                        household.Trip is null
                            ? MonthlySettlement.Balances(month, contributions)
                            : TripSettlement.Balances(contributions)
                    )
                );
                return await RecordAsync(store, householdId, actorId, month, request, now);
            },
            cancellationToken
        );
    }

    // POST /api/households/{id}/trip-settlement/reimbursements (contract 2.7.0): one of
    // the two members records a full whole-trip suggestion, at any time (no month-end
    // cutoff). Stored in the current UTC month. The same household lock and recomputed
    // suggestion as a monthly reimbursement make a duplicate get 409.
    public async Task<ReimbursementView> ReimburseTripAsync(
        string householdId,
        string actorId,
        JsonElement? body,
        CancellationToken cancellationToken
    )
    {
        var request = ExpenseReader.ReadReimbursement(body);
        var now = Now();
        return await expenses.WriteAsync(
            async store =>
            {
                var household = await SharedExpenseService.RequireMemberAsync(
                    store,
                    householdId,
                    actorId
                );
                if (household.Trip is null)
                    throw TripMissing();
                if (request is null)
                    throw Invalid();
                RequireInvolved(request, actorId);
                RequireSuggested(
                    request,
                    MonthlySettlement.Suggest(
                        TripSettlement.Balances(await store.BalancesAsync(householdId))
                    )
                );
                return await RecordAsync(
                    store,
                    householdId,
                    actorId,
                    MonthlySettlement.MonthOf(now),
                    request,
                    now
                );
            },
            cancellationToken
        );
    }

    private static TripSettlementView Trip(
        TripDates trip,
        IReadOnlyList<ReimbursementView> reimbursements,
        IReadOnlyList<BalanceContribution> contributions,
        DateTimeOffset now
    )
    {
        var balances = TripSettlement.Balances(contributions);
        var suggestions = MonthlySettlement.Suggest(balances);
        return new(
            reimbursements,
            balances,
            suggestions,
            TripSettlement.IsOverdue(
                trip,
                DateOnly.FromDateTime(now.UtcDateTime),
                suggestions.Count > 0
            )
        );
    }

    // Reimbursements of `month` (every month when null) the viewer can see.
    private static async Task<IReadOnlyList<ReimbursementView>> VisibleReimbursementsAsync(
        ISharedExpenseTransaction store,
        string householdId,
        string? month,
        FormerMember? former
    ) =>
        [
            .. (await store.ListReimbursementsAsync(householdId, month))
                .Where(reimbursement => former is null || Visible(reimbursement, former))
                .Select(ReimbursementView.From),
        ];

    private static async Task<IReadOnlyList<BalanceContribution>> ContributionsAsync(
        ISharedExpenseTransaction store,
        string householdId,
        FormerMember? former
    ) =>
        former is null
            ? await store.BalancesAsync(householdId)
            : await store.VisibleBalancesAsync(householdId, former);

    private static void RequireInvolved(ReimbursementRequest request, string actorId)
    {
        if (string.Equals(request.FromUserId, request.ToUserId, StringComparison.Ordinal))
            throw new BackendFailure(
                FailureKind.Invalid,
                ErrorCodes.SettlementSameMember,
                SameMember
            );
        if (
            !string.Equals(actorId, request.FromUserId, StringComparison.Ordinal)
            && !string.Equals(actorId, request.ToUserId, StringComparison.Ordinal)
        )
            throw new BackendFailure(
                FailureKind.Forbidden,
                ErrorCodes.SettlementNotInvolved,
                NotInvolved
            );
    }

    // The request must exactly match a current suggestion: same debtor, creditor and
    // amount.
    private static void RequireSuggested(
        ReimbursementRequest request,
        IReadOnlyList<SuggestedReimbursement> suggestions
    )
    {
        if (
            !suggestions.Any(suggestion =>
                string.Equals(suggestion.FromUserId, request.FromUserId, StringComparison.Ordinal)
                && string.Equals(suggestion.ToUserId, request.ToUserId, StringComparison.Ordinal)
                && suggestion.AmountCents == request.AmountCents
            )
        )
            throw new BackendFailure(
                FailureKind.Conflict,
                ErrorCodes.SettlementNotSuggested,
                NotSuggested
            );
    }

    // Stores the reimbursement and writes its audit row and push outbox rows.
    private static async Task<ReimbursementView> RecordAsync(
        ISharedExpenseTransaction store,
        string householdId,
        string actorId,
        string month,
        ReimbursementRequest request,
        DateTimeOffset now
    )
    {
        var reimbursement = new StoredReimbursement(
            SharedExpenseService.NewId(),
            householdId,
            month,
            request.FromUserId,
            request.ToUserId,
            request.AmountCents,
            actorId,
            now,
            null
        );
        await store.AddReimbursementAsync(reimbursement);
        var view = ReimbursementView.From(reimbursement);
        await SharedExpenseService.AuditAsync(
            store,
            householdId,
            actorId,
            "reimbursement.created",
            null,
            view,
            null,
            month,
            now
        );
        return view;
    }

    private static BackendFailure Invalid() =>
        new(FailureKind.Invalid, ErrorCodes.HouseholdInvalidData, HouseholdService.InvalidData);

    private static BackendFailure TripMissing() =>
        new(FailureKind.NotFound, ErrorCodes.SettlementTripNotFound, TripNotFound);

    // GET /api/households/{id}/audit[?expenseId=]: current and former members, also
    // after archiving. Newest first; the household history is limited to 500 events.
    public Task<IReadOnlyList<AuditEventView>> AuditAsync(
        string householdId,
        string userId,
        string? expenseId,
        CancellationToken cancellationToken
    ) =>
        expenses.ReadAsync<IReadOnlyList<AuditEventView>>(
            async store =>
            {
                var membership = await SharedExpenseService.HistoricalMemberAsync(
                    store,
                    householdId,
                    userId
                );
                // An id PostgreSQL text cannot hold matches no event.
                if (expenseId is not null && !SharedExpenseService.Storable(expenseId))
                    return [];
                var viewer = membership.LeftAt is { } leftAt
                    ? new FormerMember(userId, leftAt)
                    : null;
                return
                [
                    .. (
                        await store.AuditEventsAsync(
                            householdId,
                            expenseId,
                            viewer,
                            expenseId is null ? AuditLimit : null
                        )
                    ).Select(entry => new AuditEventView(
                        entry.Id,
                        entry.HouseholdId,
                        entry.ExpenseId,
                        entry.ActorId,
                        entry.Action,
                        entry.BeforeJson,
                        entry.AfterJson,
                        entry.CreatedAt.ToUnixTimeMilliseconds()
                    )),
                ];
            },
            cancellationToken
        );

    // A former member keeps reimbursements recorded by the time they left, and those
    // they sent or received.
    private static bool Visible(StoredReimbursement reimbursement, FormerMember viewer) =>
        reimbursement.CreatedAt <= viewer.LeftAt
        || string.Equals(reimbursement.FromUserId, viewer.UserId, StringComparison.Ordinal)
        || string.Equals(reimbursement.ToUserId, viewer.UserId, StringComparison.Ordinal);

    private DateTimeOffset Now() => MembershipDates.Truncate(clock.GetUtcNow());
}
