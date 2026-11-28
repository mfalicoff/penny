using Penny.Backend.Domain.Households;

namespace Penny.Backend.Application.Households;

// GET /api/households/{id}/trip-settlement (contract 2.7.0): a shared trip's visible
// reimbursements of every month, every member's whole-trip balance, the full
// transfers that settle the trip, and whether it is overdue (the trip has ended and
// still has a suggestion).
public sealed record TripSettlementView(
    IReadOnlyList<ReimbursementView> Reimbursements,
    IReadOnlyList<MemberBalance> Balances,
    IReadOnlyList<SuggestedReimbursement> Suggestions,
    bool Overdue
);
