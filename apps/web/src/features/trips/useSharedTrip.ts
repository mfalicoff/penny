import { useQuery, type UseQueryResult } from "@tanstack/react-query";
import { householdDetailQuery, householdExpensesQuery, tripSettlementQuery } from "../../api/households";
import { useMemo } from "react";
import type { SharedExpense, TripSettlement } from "../../api/schemas";
import type { RecapResult } from "../households/BalancesTab";
import { useAccountEmail } from "../../auth/account";
import { findMe, isCurrent } from "../households/model";
import { useLedgerWorkspace } from "../organize/workspace";
import { privateExpenses, sharedTripTotals, tripMonth, tripRecap, tripSettled, type SharedTrip } from "./model";

/**
 * A shared trip's numbers for the trip list (cards `iphone-trips`, `web-trips`): its members, the
 * trip total, your share (your splits plus your private expenses from before sharing) and your
 * balance across the whole trip. Private expenses are in the ledger currency, so a trip in another
 * currency leaves them out rather than add up two currencies. With `balance` or `settled`, it also
 * reads the trip's whole-trip settlement: a trip settles as a whole, so it's settled once nothing
 * is left to pay back.
 */
export function useSharedTripNumbers(household: SharedTrip, { balance = false, settled = false }: { balance?: boolean; settled?: boolean } = {}) {
  const email = useAccountEmail();
  const workspace = useLedgerWorkspace();
  const detail = useQuery(householdDetailQuery(email, household.id));
  const expenses = useQuery(householdExpensesQuery(email, household.id));
  const month = tripMonth(household.trip);
  const settlement = useQuery({ ...tripSettlementQuery(email, household.id), enabled: balance || settled });
  const me = detail.data ? findMe(detail.data.members, email)?.userId : undefined;
  const mine = workspace.ledger?.currency === household.currency ? privateExpenses(workspace.ledger, household.id) : [];
  const totals = detail.data && expenses.data ? sharedTripTotals(expenses.data, me, mine, household.trip) : null;
  return {
    detail,
    expenses,
    me,
    mine,
    month,
    members: detail.data?.members.filter(isCurrent) ?? [],
    totals,
    balance: me ? settlement.data?.balances.find((row) => row.userId === me)?.balanceCents : undefined,
    balanceLoading: balance && settlement.isPending,
    failed: detail.isError || expenses.isError,
    settled: settled && expenses.data && settlement.data ? tripSettled(expenses.data, settlement.data) : false,
  };
}

/**
 * A shared trip's whole-trip settlement and expenses, together in the month recap's shape
 * (`tripRecap`), so the balances screens show the whole trip: what each person paid and their
 * share come from every expense, and balances and suggestions from the trip settlement.
 */
export function useTripRecap(settlement: UseQueryResult<TripSettlement>, expenses: UseQueryResult<SharedExpense[]>, month: string): RecapResult {
  const data = useMemo(() => (settlement.data && expenses.data ? tripRecap(settlement.data, expenses.data, month) : undefined), [settlement.data, expenses.data, month]);
  return {
    data,
    isPending: settlement.isPending || expenses.isPending,
    error: settlement.error ?? expenses.error,
    isFetching: settlement.isFetching || expenses.isFetching,
    refetch: () => Promise.all([settlement.refetch(), expenses.refetch()]),
  };
}
