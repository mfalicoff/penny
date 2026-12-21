import type { Kind, Receipt } from "@domain/ledger.ts";
import { useQuery } from "@tanstack/react-query";
import { householdsQuery } from "../../api/households";
import type { Household, SplitMode } from "../../api/schemas";
import { useAccountEmail } from "../../auth/account";
import { Icon } from "../../design/Icon";
import { DetailList } from "./EntryParts";
import type { ShareMode } from "./model";

/**
 * What Add entry carries over when it switches between a personal entry and a household's shared
 * expense, so changing where the expense goes never loses what was typed. The category travels by
 * name: shared expenses store it by value, personal entries by the ledger's id.
 */
export interface EntrySeed {
  amount: string;
  title: string;
  date: string;
  categoryName?: string;
  accountId: string;
  note: string;
  receipt: Receipt | null;
  /** MAZ-151 phase 2: the currency `amount` is typed in; absent for the form's own default currency. */
  currency?: string;
  /** The personal split chosen in the Split view (Just me), so going back to a personal entry keeps it. */
  personalSplit?: { mode: ShareMode; input: string };
  /** Who paid and each member's share, chosen in the Split view before the shared form opens. */
  sharedSplit?: SeedShares;
}

/** A household split as the Split view hands it over. */
export interface SeedShares {
  payerUserId: string;
  mode: SplitMode;
  /** Typed amounts by member, in `currency`. */
  exact: Record<string, string>;
  /** Typed percentages by member. */
  percent: Record<string, string>;
  /** The currency `exact` is typed in: the one paid, which may not be the household's. */
  currency: string;
}

/** Where a new entry goes: `householdId: null` is the personal ledger (with the kind to start on). */
export interface ScopeChoice {
  householdId: string | null;
  kind?: Kind;
}

/** The household choice Add entry offers; both forms render it the same way. */
export interface HouseholdScope {
  households: Household[];
  /** The household the form is for, or null for a personal entry. */
  current: string | null;
  onChoose: (choice: ScopeChoice, seed: EntrySeed) => void;
}

/** The households a new entry can go to. Empty while loading, offline or in the demo: Add entry then offers only personal. */
export function useHouseholdChoices(): Household[] {
  const email = useAccountEmail();
  const list = useQuery(householdsQuery(email));
  return list.data ?? [];
}

export const PERSONAL_HINT = "Choose a household to split this expense with its members.";
export const sharedHint = (name: string) => `Shared with ${name}: everyone there sees the full amount, and only your share counts in your spending.`;

/**
 * "Household" in Add entry, as the cards' row (after Trip on `iphone-entry-extras`,
 * `ipad-add-entry` and `web-add-entry`): where the expense goes, Personal or the household's name.
 * It opens the Split view (`SplitDialog`), the one place that choice is made, rather than a menu of
 * its own. The hint is read by assistive technology only.
 */
export function HouseholdField({ value, hint, onOpen, chevron }: { value: string; hint: string; onOpen: () => void; chevron?: "down" | "forward" }) {
  return (
    <button type="button" className="entry-row entry-row--button" aria-haspopup="dialog" aria-description={hint} onClick={onOpen}>
      <Icon name="home" size={18} />
      <span className="entry-row__label">Household</span>
      <span className="entry-row__value">
        {value}
        {chevron ? <Icon name={chevron === "down" ? "chevron-down" : "chevron-forward"} size={13} weight={48} /> : null}
      </span>
    </button>
  );
}

/** The Household row in its own inset list, as `iphone-entry-extras` draws it under Trip. */
export function HouseholdRowList(props: { value: string; hint: string; onOpen: () => void }) {
  return (
    <DetailList>
      <HouseholdField {...props} chevron="forward" />
    </DetailList>
  );
}
