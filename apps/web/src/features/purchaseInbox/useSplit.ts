import { entryAmounts, parseAmount } from "@domain/currency.ts";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { householdDetailQuery } from "../../api/households";
import type { Household, HouseholdMember, SplitMode } from "../../api/schemas";
import { useAccountEmail, useAccountMe } from "../../auth/account";
import { formatCents } from "../../design/Money";
import { currencySymbolFor, formatMinor } from "../entries/currency";
import { minorToInput, type ShareMode } from "../entries/model";
import type { RateLookup } from "../entries/currency";
import { useRateLookup, useShownRate, type RateMode } from "../entries/RateRow";
import { eligibleMembers, findMe, memberName } from "../households/model";
import { personalInputFor, personalReady, previewShares, sharedMoney, sharedReady, splitFooter, startShares, type PersonalSplit, type SharedSplit, type SharesPreview, type SplitRate } from "./split";
import type { PersonalTarget, SplitTarget } from "./SplitPage";

/** A member as the Split page names them: "You", else their first name ("Jo"), else their email. */
const shortName = (member: HouseholdMember, meId: string | undefined) => (member.userId === meId ? "You" : member.displayName && !member.deleted ? (member.displayName.split(/\s+/)[0] ?? member.displayName) : memberName(member));

/** Where a split starts: the target, and the splits already chosen for it. */
export interface SplitStart {
  targetId?: string | null;
  personal?: PersonalSplit;
  shared?: SharedSplit;
}

export interface SplitInput {
  /** The ledger's home currency. */
  home: string;
  /** The households and shared trips it can go to; empty offers Just me only. */
  choices: Household[];
  /** The amount as typed, in `code`. It may be missing or not an amount yet. */
  amount: string;
  /** The currency paid. */
  code: string;
  date: string;
  /** A typed rate, or null for the looked-up one. */
  rateInput: string | null;
  /** The currency `rateInput` is per unit of (`code` to this); it is ignored while the split's own is another. Absent: it always applies. */
  rateInputBase?: string | undefined;
  start?: SplitStart | undefined;
  /**
   * When the server doesn't say who you are by id (`GET /api/auth/me` without `userId`), still offer
   * households and find yourself among the chosen one's members by email, as the shared expense form does.
   */
  byEmail?: boolean | undefined;
  /** After the target changes (the shares start over). */
  onTarget?: ((id: string | null) => void) | undefined;
}

export interface SplitState {
  targetId: string | null;
  /** The chosen household or shared trip, or undefined for Just me. */
  household: Household | undefined;
  chooseTarget: (id: string | null) => void;
  /** Whether a household can be chosen at all. */
  canShare: boolean;
  /** The currency the amount is recorded in: the household's, else home. */
  base: string;
  foreign: boolean;
  lookup: RateLookup;
  rateMode: RateMode;
  /** `base` per unit of `code`, typed or looked up; null when there is none (or none is needed). */
  rate: string | null;
  splitRate: SplitRate | null;
  /** The amount in `code`'s minor units, or null when there isn't one. */
  amountMinor: number | null;
  members: HouseholdMember[] | null;
  memberIds: string[];
  shared: SharedSplit;
  preview: SharesPreview;
  /** The shared expense's money fields, or null while it can't be saved (`sharedMoney`). */
  money: ReturnType<typeof sharedMoney>;
  personal: PersonalSplit;
  /** Whether the split as it stands can be confirmed (`personalReady`, `sharedReady`). */
  ready: boolean;
  /** Why it can't be, when the Split page doesn't already say. */
  hint: string | null;
  /** What `SplitPage` draws. */
  page: {
    choices: Household[];
    targetId: string | null;
    onTarget: (id: string | null) => void;
    code: string;
    total: number | null;
    money: (amount: number) => string;
    homeMoney: (amount: number) => string;
    symbol: string;
    canShare: boolean;
    shared: SplitTarget | null;
    personal: PersonalTarget;
  };
}

/**
 * The state and rules behind the Split page (`SplitPage`), for any owner: the purchase dialog
 * (MAZ-291) and the entry forms' Split view (`SplitDialog`). Where the expense goes (Just me, a
 * household or a shared trip), the personal split, who paid and each member's share, with the
 * previews and footers. The amount may be missing: then nothing is previewed and only a split
 * that needs no total is `ready`. The rate is looked up in the currency the target records in.
 */
export function useSplit({ home, choices, amount, code, date, rateInput, rateInputBase, start, byEmail = false, onTarget }: SplitInput): SplitState {
  const email = useAccountEmail();
  const accountId = useAccountMe().userId;
  // The payer starts as you; "" until it is known who you are (`byEmail`).
  const fresh = (): SharedSplit => ({ payerUserId: accountId ?? "", mode: "equal", exact: {}, percent: {} });
  const [targetId, setTargetId] = useState<string | null>(start?.targetId ?? null);
  const [chosen, setShared] = useState<SharedSplit>(() => start?.shared ?? fresh());
  const [personal, setPersonal] = useState<PersonalSplit>(() => start?.personal ?? { mode: "full", input: "" });

  const canShare = (Boolean(accountId) || byEmail) && choices.length > 0;
  const household = targetId ? choices.find((choice) => choice.id === targetId) : undefined;
  const detail = useQuery({ ...householdDetailQuery(email, targetId ?? ""), enabled: Boolean(targetId) });
  const meId = accountId ?? (byEmail && detail.data && detail.data.household.id === targetId ? findMe(detail.data.members, email)?.userId : undefined);
  const shared: SharedSplit = chosen.payerUserId || !meId ? chosen : { ...chosen, payerUserId: meId };
  const base = household?.currency ?? home;
  const foreign = code !== base;
  const typed = rateInputBase === undefined || rateInputBase === base ? rateInput : null;
  const lookup = useRateLookup(base, code, date, foreign);
  const shown = useShownRate(lookup);
  const rateMode: RateMode = !foreign
    ? { mode: "loading" }
    : lookup.state === "manual" && typed === null
      ? { mode: "manual", reason: lookup.reason }
      : typed !== null
        ? { mode: "edited", published: lookup.state === "rate" ? lookup.rate : null }
        : lookup.state === "rate"
          ? { mode: "auto", rate: lookup.rate, refreshing: false }
          : shown.rate
            ? { mode: "auto", rate: shown.rate, refreshing: true }
            : { mode: "loading" };
  const typedRate = typed !== null ? validRate(typed) : null;
  const rate = !foreign ? null : typed !== null ? typedRate : rateMode.mode === "auto" ? rateMode.rate.rate : null;
  const splitRate: SplitRate | null = !foreign ? null : typedRate ? { rate: typedRate, status: "edited" } : rateMode.mode === "auto" ? { rate: rateMode.rate.rate, status: rateMode.rate.status, rateDate: rateMode.rate.rateDate } : null;

  const amountMinor = safeAmount(amount, code);
  const paidMoney = (value: number) => formatMinor(value, code, home);
  const anyMoney = (value: number, currency: string) => (currency === code ? paidMoney(value) : formatCents(value, currency));

  // Who the expense is split among: you first, then everyone in it on the expense's date.
  const members = (() => {
    if (!household || !detail.data || detail.data.household.id !== household.id) return null;
    const eligible = /^\d{4}-\d{2}-\d{2}$/.test(date) ? eligibleMembers(detail.data, date) : detail.data.members;
    return [...eligible.filter((member) => member.userId === meId), ...eligible.filter((member) => member.userId !== meId)];
  })();
  const memberIds = members?.map((member) => member.userId) ?? [];
  const preview = previewShares(amountMinor, code, memberIds, shared);
  const payerIn = memberIds.includes(shared.payerUserId);
  const money = household && amountMinor !== null && payerIn ? sharedMoney({ amount: amountMinor, code, householdCurrency: household.currency, ids: memberIds, split: shared, rate: splitRate }) : null;
  const nameOf = (userId: string) => {
    const member = members?.find((candidate) => candidate.userId === userId);
    return member ? shortName(member, meId) : "Someone";
  };
  const footer =
    household && members && meId && amountMinor !== null
      ? splitFooter({ household, code, amount: amountMinor, rate: splitRate, ids: memberIds, meId, split: shared, preview, name: nameOf, money: anyMoney })
      : null;
  const mine = preview.status === "ok" && meId ? (preview.shares.find((share) => share.userId === meId)?.amount ?? null) : null;

  // Just me: the entry form's personal split, worked out as it will be saved.
  const worked = (() => {
    if (personal.mode === "full") return { share: amountMinor === null ? null : foreign ? null : amountMinor, error: null };
    try {
      if (amountMinor === null || (foreign && !rate)) return { share: null, error: null };
      const amounts = entryAmounts({ amount, currency: code, home, rate: rate ?? undefined, mode: personal.mode, split: personal.input });
      return { share: amounts.share, error: null };
    } catch (error) {
      return { share: null, error: personal.input.trim() ? (error instanceof Error ? error.message : "Check your share.") : null };
    }
  })();
  const personalShare = personal.mode === "full" && foreign && amountMinor !== null && rate ? safeConvert(amount, code, home, rate) : worked.share;

  function chooseTarget(id: string | null) {
    setTargetId(id);
    setShared(fresh());
    onTarget?.(id);
  }

  const hasAmount = amountMinor !== null;
  const ready = household ? Boolean(meId) && members !== null && sharedReady({ hasAmount, ids: memberIds, split: shared, preview }) : targetId === null && worked.error === null && personalReady(personal, hasAmount);
  const hint = ready
    ? null
    : household
      ? members === null
        ? null
        : !hasAmount && shared.mode !== "equal"
          ? "Enter the amount first. Without it, only an equal split can be set."
          : !payerIn
            ? "Choose who paid."
            : null
      : targetId !== null
        ? "This household isn't available right now."
        : !hasAmount && (personal.mode === "amount" || personal.mode === "percent")
          ? "Enter the amount first. Without it, only All mine or a number of people can be set."
          : worked.error !== null
            ? null
            : personal.mode === "equal"
              ? "Split between 2 and 100 people."
              : personal.mode === "amount"
                ? "Enter your share."
                : "Enter your percentage.";

  return {
    targetId,
    household,
    chooseTarget,
    canShare,
    base,
    foreign,
    lookup,
    rateMode,
    rate,
    splitRate,
    amountMinor,
    members,
    memberIds,
    shared,
    preview,
    money,
    personal,
    ready,
    hint,
    page: {
      choices,
      targetId,
      onTarget: chooseTarget,
      code,
      total: amountMinor,
      money: paidMoney,
      homeMoney: (value: number) => formatCents(value, home),
      symbol: currencySymbolFor(code, home),
      canShare,
      shared:
        household && meId
          ? {
              household,
              members,
              meId,
              split: shared,
              preview,
              mine,
              footer,
              name: (member: HouseholdMember) => shortName(member, meId),
              onSplit: setShared,
              onMode: (mode: SplitMode) => {
                setShared(startShares(shared, mode, amountMinor, memberIds, (value) => minorToInput(value, code)));
              },
            }
          : null,
      personal: {
        mode: personal.mode,
        input: personal.input,
        share: personalShare,
        error: worked.error,
        onMode: (mode: ShareMode) => {
          setPersonal((previous) => ({ mode, input: personalInputFor(previous, mode) }));
        },
        onInput: (value: string) => {
          setPersonal((previous) => ({ ...previous, input: value }));
        },
      },
    },
  };
}

function safeAmount(value: string, code: string): number | null {
  try {
    const amount = parseAmount(value, code);
    return amount > 0 ? amount : null;
  } catch {
    return null;
  }
}

function safeConvert(amount: string, code: string, home: string, rate: string): number | null {
  try {
    return entryAmounts({ amount, currency: code, home, rate, mode: "full", split: "" }).total;
  } catch {
    return null;
  }
}

function validRate(value: string): string | null {
  const trimmed = value.trim();
  return /^\d{1,9}(\.\d{1,8})?$/.test(trimmed) && Number(trimmed) > 0 ? trimmed : null;
}
