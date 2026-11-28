using Penny.Backend.Application.Households;

namespace Penny.Backend.Api.Contracts;

// Contract schema `TripSettlement` (2.7.0), returned without an envelope.
public sealed record TripSettlementResponse(
    IReadOnlyList<ReimbursementResponse> Reimbursements,
    IReadOnlyList<BalanceResponse> Balances,
    IReadOnlyList<SuggestionResponse> Suggestions,
    bool Overdue
)
{
    public static TripSettlementResponse From(TripSettlementView settlement) =>
        new(
            [.. settlement.Reimbursements.Select(ReimbursementResponse.From)],
            [
                .. settlement.Balances.Select(balance => new BalanceResponse(
                    balance.UserId,
                    balance.BalanceCents
                )),
            ],
            [
                .. settlement.Suggestions.Select(suggestion => new SuggestionResponse(
                    suggestion.FromUserId,
                    suggestion.ToUserId,
                    suggestion.AmountCents
                )),
            ],
            settlement.Overdue
        );
}
