import { convertAmount, parseAmount, type RateStatus } from "@domain/currency.ts";
import type { Transaction } from "@domain/ledger.ts";
import type { Allocation, Household, PurchaseInboxItem, SharedExpense, SplitMode } from "../../api/schemas";
import { shortDate } from "../entries/currency";
import { minorToInput, type ShareMode } from "../entries/model";
import { equalSplit, parsePercent, percentSplit, pointsToInput } from "../households/model";

/**
 * Where a captured purchase goes (MAZ-291 phase 3, cards `web-capture-split-shares`,
 * `web-capture-split-personal`, `web-capture-added`): the pure rules behind the purchase dialog's
 * Split page and the Done list's "where it went" line.
 *
 * The shares are typed and shown in the currency the purchase was paid in, as the cards draw
 * them ("Recorded in CAD"). A household or trip that settles in another currency stores its total
 * and splits in its own currency (contract 2.6.0), so the shares are carried over at the rate:
 * equal and percent splits are unit-free, and amounts are apportioned to the converted total.
 */

export interface Share {
  userId: string;
  amount: number;
}

export interface SharedSplit {
  payerUserId: string;
  mode: SplitMode;
  /** Typed amounts, in the purchase's currency. */
  exact: Record<string, string>;
  /** Typed percentages ("40", "33.34"). */
  percent: Record<string, string>;
}

export type SharesPreview =
  | { status: "empty" }
  | { status: "invalid" }
  | { status: "ok"; shares: Share[] }
  /** Amounts: `assigned` and `left` in minor units. Percent: in basis points. */
  | { status: "off"; unit: "amount" | "percent"; assigned: number; left: number };

const minor = (text: string, code: string): number | null => {
  const value = text.trim();
  if (value === "") return 0;
  try {
    return parseAmount(value, code);
  } catch {
    return null;
  }
};

/** Equal percentages in basis points, the leftover to the first people: 4 → 25 each; 3 → 33.34, 33.33, 33.33. */
export function equalPercents(ids: readonly string[]): Record<string, string> {
  if (!ids.length) return {};
  const each = Math.floor(10_000 / ids.length);
  const left = 10_000 - each * ids.length;
  return Object.fromEntries(ids.map((id, index) => [id, pointsToInput(each + (index < left ? 1 : 0))]));
}

/**
 * Amounts and Percent start from the equal split (as the cards propose), so changing one share
 * leaves the rest to fix. Shares already typed for a person are kept.
 */
export function startShares(split: SharedSplit, mode: SplitMode, total: number | null, ids: readonly string[], format: (amount: number) => string): SharedSplit {
  if (mode === "exact" && total !== null && total > 0) {
    const equal = equalShares(total, ids);
    const exact = { ...split.exact };
    for (const share of equal) if (exact[share.userId] === undefined) exact[share.userId] = format(share.amount);
    return { ...split, mode, exact };
  }
  if (mode === "percent") {
    const start = equalPercents(ids);
    const percent = { ...split.percent };
    for (const id of ids) if (percent[id] === undefined) percent[id] = start[id] ?? "0";
    return { ...split, mode, percent };
  }
  return { ...split, mode };
}

/** The equal split in the people's order (leftover cents as the server gives them, to the lowest ids). */
function equalShares(total: number, ids: readonly string[]): Share[] {
  const byId = new Map(equalSplit(total, ids).map((share) => [share.userId, share.amountCents]));
  return ids.map((userId) => ({ userId, amount: byId.get(userId) ?? 0 }));
}

/** Each person's share of `total` (minor units of `code`), or why there is none yet. */
export function previewShares(total: number | null, code: string, ids: readonly string[], split: Pick<SharedSplit, "mode" | "exact" | "percent">): SharesPreview {
  if (total === null || total < 1 || !ids.length) return { status: "empty" };
  if (split.mode === "equal") return { status: "ok", shares: equalShares(total, ids) };
  if (split.mode === "exact") {
    const amounts = ids.map((userId) => ({ userId, amount: minor(split.exact[userId] ?? "", code) }));
    if (amounts.some((share) => share.amount === null)) return { status: "invalid" };
    const shares = amounts as Share[];
    const assigned = shares.reduce((sum, share) => sum + share.amount, 0);
    return assigned === total ? { status: "ok", shares } : { status: "off", unit: "amount", assigned, left: total - assigned };
  }
  const points = ids.map((userId) => ({ userId, percentBasisPoints: (split.percent[userId] ?? "").trim() === "" ? 0 : parsePercent(split.percent[userId] ?? "") }));
  if (points.some((item) => item.percentBasisPoints === null)) return { status: "invalid" };
  const valid = points as { userId: string; percentBasisPoints: number }[];
  const assigned = valid.reduce((sum, item) => sum + item.percentBasisPoints, 0);
  if (assigned !== 10_000) return { status: "off", unit: "percent", assigned, left: 10_000 - assigned };
  const byId = new Map(percentSplit(total, valid).map((share) => [share.userId, share.amountCents]));
  return { status: "ok", shares: ids.map((userId) => ({ userId, amount: byId.get(userId) ?? 0 })) };
}

/**
 * Shares carried to another total in proportion (largest remainder, ties to the earlier person),
 * so they add up to it exactly: amounts typed in the purchase's currency become the household's.
 */
export function apportion(shares: readonly Share[], total: number): Share[] {
  const sum = shares.reduce((acc, share) => acc + share.amount, 0);
  if (sum <= 0) return shares.map((share, index) => ({ userId: share.userId, amount: index === 0 ? total : 0 }));
  const parts = shares.map((share, index) => {
    const exact = BigInt(share.amount) * BigInt(total);
    const floor = exact / BigInt(sum);
    return { userId: share.userId, index, amount: Number(floor), rest: exact - floor * BigInt(sum) };
  });
  let left = total - parts.reduce((acc, part) => acc + part.amount, 0);
  for (const part of [...parts].sort((a, b) => (b.rest > a.rest ? 1 : b.rest < a.rest ? -1 : a.index - b.index))) {
    if (left <= 0) break;
    part.amount += 1;
    left -= 1;
  }
  return parts.map(({ userId, amount }) => ({ userId, amount }));
}

/** The personal split as the entry form keeps it: the mode and its one input (a head count, an amount or a percentage). */
export interface PersonalSplit {
  mode: ShareMode;
  input: string;
}

/** The input a personal split starts with when its mode changes: 2 people, 50%, or what was typed. */
export function personalInputFor(previous: PersonalSplit, mode: ShareMode): string {
  if (mode === "equal") return previous.mode === "equal" ? previous.input : "2";
  if (mode === "percent") return "50";
  return mode === "full" ? "" : previous.input;
}

/**
 * Whether a personal split can be confirmed as typed. Without an amount only the choices that
 * need no total can be: All mine, or a head count. With one, an amount or a percentage must be typed
 * (whether it fits the total is the entry's own check, `entryAmounts`).
 */
export function personalReady(split: PersonalSplit, hasAmount: boolean): boolean {
  if (split.mode === "full") return true;
  if (split.mode === "equal") {
    const people = split.input.trim() === "" ? Number.NaN : Number(split.input);
    return Number.isInteger(people) && people >= 2 && people <= 100;
  }
  return hasAmount && split.input.trim() !== "";
}

/**
 * Whether a household split can be confirmed: the payer is one of its people and the shares add
 * up. Without an amount only an equal split can be, since amounts and percentages need the total.
 */
export function sharedReady(input: { hasAmount: boolean; ids: readonly string[]; split: Pick<SharedSplit, "payerUserId" | "mode">; preview: SharesPreview }): boolean {
  const { hasAmount, ids, split, preview } = input;
  if (!ids.length || !ids.includes(split.payerUserId)) return false;
  return hasAmount ? preview.status === "ok" : split.mode === "equal";
}

/**
 * Typed amounts carried from one currency to another total (`apportion`), as text in the new
 * currency: shares typed in the currency paid become the household's and add up to its total.
 * Null when a share isn't an amount or nothing is assigned, so there is nothing to carry.
 */
export function carryExact(exact: Readonly<Record<string, string>>, from: string, ids: readonly string[], total: number, to: string): Record<string, string> | null {
  if (total < 1 || !ids.length) return null;
  const amounts = ids.map((userId) => ({ userId, amount: minor(exact[userId] ?? "", from) }));
  if (amounts.some((share) => share.amount === null)) return null;
  const shares = amounts as Share[];
  if (shares.reduce((sum, share) => sum + share.amount, 0) <= 0) return null;
  return Object.fromEntries(apportion(shares, total).map((share) => [share.userId, minorToInput(share.amount, to)]));
}

/** The rate a shared purchase in another currency is recorded at: household units per unit, as the contract stores it. */
export interface SplitRate {
  rate: string;
  status: RateStatus;
  rateDate?: string | undefined;
}

/**
 * The shared expense's money fields: the total, splits and, when paid in another currency than
 * the household's, what was paid and the rate (contract 2.6.0). Null while the shares don't add
 * up or a rate is missing.
 */
export function sharedMoney(input: {
  amount: number;
  code: string;
  householdCurrency: string;
  ids: readonly string[];
  split: SharedSplit;
  rate: SplitRate | null;
}): { totalCents: number; splitMode: SplitMode; allocations?: Allocation[]; originalAmount?: number; originalCurrency?: string; rate?: string; rateStatus?: RateStatus; rateDate?: string } | null {
  const { amount, code, householdCurrency, ids, split, rate } = input;
  const preview = previewShares(amount, code, ids, split);
  if (preview.status !== "ok") return null;
  const foreign = code !== householdCurrency;
  if (foreign && !rate) return null;
  const totalCents = foreign && rate ? convertAmount(amount, code, rate.rate, householdCurrency) : amount;
  if (totalCents < 1) return null;
  const allocations: Allocation[] | undefined =
    split.mode === "exact"
      ? (foreign ? apportion(preview.shares, totalCents) : preview.shares).map((share) => ({ userId: share.userId, amountCents: share.amount }))
      : split.mode === "percent"
        ? ids.map((userId) => ({ userId, percentBasisPoints: parsePercent(split.percent[userId] ?? "0") ?? 0 }))
        : undefined;
  return {
    totalCents,
    splitMode: split.mode,
    ...(allocations ? { allocations } : {}),
    ...(foreign && rate
      ? { originalAmount: amount, originalCurrency: code, rate: rate.rate, rateStatus: rate.status, ...(rate.rateDate && rate.status !== "edited" ? { rateDate: rate.rateDate } : {}) }
      : {}),
  };
}

/** The household's own shares: the same split of its total. */
export function householdShares(total: number, ids: readonly string[], split: SharedSplit, shares: readonly Share[]): Share[] {
  if (split.mode === "equal") return equalShares(total, ids);
  if (split.mode === "exact") return apportion(shares, total);
  const points = ids.map((userId) => ({ userId, percentBasisPoints: parsePercent(split.percent[userId] ?? "0") ?? 0 }));
  const byId = new Map(percentSplit(total, points).map((share) => [share.userId, share.amountCents]));
  return ids.map((userId) => ({ userId, amount: byId.get(userId) ?? 0 }));
}

/* ---------- words ---------- */

/** "Jo", "Jo and Mira", "Jo, Mira and Sam". */
export function nameList(names: readonly string[]): string {
  if (names.length <= 1) return names[0] ?? "";
  return `${names.slice(0, -1).join(", ")} and ${names[names.length - 1] ?? ""}`;
}

const capitalize = (text: string) => text.charAt(0).toUpperCase() + text.slice(1);

/** Who owes whom, lower case: "Jo owes you $27.09", "Jo, Mira and Sam owe you €22.25 between them", "you owe Jo $27.09". */
export function owesClause(input: { payerUserId: string; meId: string; shares: readonly Share[]; name: (userId: string) => string; money: (amount: number) => string }): string {
  const { payerUserId, meId, shares, name, money } = input;
  if (payerUserId === meId) {
    const others = shares.filter((share) => share.userId !== meId && share.amount > 0);
    if (!others.length) return "nobody owes you anything";
    const sum = others.reduce((acc, share) => acc + share.amount, 0);
    if (others.length === 1) return `${name(others[0]?.userId ?? "")} owes you ${money(sum)}`;
    return `${nameList(others.map((share) => name(share.userId)))} owe you ${money(sum)} between them`;
  }
  const mine = shares.find((share) => share.userId === meId)?.amount ?? 0;
  return mine > 0 ? `you owe ${name(payerUserId)} ${money(mine)}` : `you don't owe ${name(payerUserId)} anything`;
}

/** One EUR in the purchase's currency, from a household-per-purchase rate: "1 EUR = 1.4612 CAD, Nov 6". */
export function inverseRateText(rate: SplitRate, code: string, householdCurrency: string): string {
  const inverse = (1 / Number(rate.rate)).toFixed(4);
  return `1 ${householdCurrency} = ${inverse} ${code}${rate.rateDate && rate.status !== "edited" ? `, ${shortDate(rate.rateDate)}` : ""}`;
}

/**
 * The Split page's footer (cards `web-capture-split-shares`, `iphone-capture-split-*`): who owes
 * whom, and for a household in another currency what the purchase counts as in its balances.
 */
export function splitFooter(input: {
  household: Pick<Household, "name" | "currency">;
  code: string;
  amount: number;
  rate: SplitRate | null;
  ids: readonly string[];
  meId: string;
  split: SharedSplit;
  preview: SharesPreview;
  name: (userId: string) => string;
  money: (amount: number, currency: string) => string;
}): string | null {
  const { household, code, amount, rate, ids, meId, split, preview, name, money } = input;
  const foreign = code !== household.currency;
  if (!foreign) {
    if (preview.status !== "ok") return null;
    const clause = owesClause({ payerUserId: split.payerUserId, meId, shares: preview.shares, name, money: (value) => money(value, code) });
    const everyone = ids.length === 2 ? "both of you" : `all ${String(ids.length)} of you`;
    return `${capitalize(clause)}. The expense is added to ${household.name} for ${everyone}.`;
  }
  if (!rate) return `Recorded in ${code}. Enter the rate to see what it counts as in ${household.name}'s balances.`;
  const total = convertAmount(amount, code, rate.rate, household.currency);
  const counts = `In ${household.name}'s balances it counts as ${money(total, household.currency)} (${inverseRateText(rate, code, household.currency)})`;
  if (preview.status !== "ok") return `Recorded in ${code}. ${counts}.`;
  const shares = householdShares(total, ids, split, preview.shares);
  const clause = owesClause({ payerUserId: split.payerUserId, meId, shares, name, money: (value) => money(value, household.currency) });
  return `Recorded in ${code}, as you paid. ${counts}, so ${clause}.`;
}

/** The red banner while shares don't add up: "$4.18 left to assign. The shares have to add up to $54.18." */
export function offText(preview: SharesPreview, total: number, money: (amount: number) => string): string | null {
  if (preview.status === "invalid") return "Some shares aren't valid numbers yet.";
  if (preview.status !== "off") return null;
  if (preview.unit === "amount") {
    return `${money(Math.abs(preview.left))} ${preview.left > 0 ? "left to assign" : "too much"}. The shares have to add up to ${money(total)}.`;
  }
  return `${pointsToInput(Math.abs(preview.left))}% ${preview.left > 0 ? "left to assign" : "too much"}. The percentages have to add up to 100%.`;
}

/** "Shares · $50.00 of $54.18", or "90% of 100%". */
export function assignedText(preview: SharesPreview, total: number, money: (amount: number) => string): string | null {
  if (preview.status === "off") return preview.unit === "amount" ? `${money(preview.assigned)} of ${money(total)}` : `${pointsToInput(preview.assigned)}% of 100%`;
  if (preview.status === "ok") return `${money(total)} of ${money(total)}`;
  return null;
}

/** Just me's note (card `web-capture-split-personal`). */
export function personalNote(mode: ShareMode, people: number | null, total: string): string {
  const rest = `Only your share counts toward your spending; the ${total} total stays on the entry.`;
  if (mode === "full") return "All of it counts toward your spending.";
  if (mode === "equal" && people !== null) return `Split ${String(people)} ways with people outside Penny. ${rest}`;
  return rest;
}

/* ---------- where it went (Done) ---------- */

export interface WentLine {
  icon: "trash" | "people" | "airplane" | "person-add" | "link";
  text: string;
  /** "· yours $27.09". */
  detail: string | null;
  /** The household's own amount under the purchase's, when it settles in another currency ("€282.37"). */
  under: string | null;
  discarded: boolean;
}

/** What the viewer's share of a shared expense is in their home currency, when it can be known. */
export function myHomeShare(expense: Pick<SharedExpense, "splits" | "home">, householdCurrency: string, meId: string | undefined, home: string): number | null {
  if (expense.home && expense.home.currency === home) return expense.home.shareCents;
  if (householdCurrency !== home || !meId) return null;
  return expense.splits.find((split) => split.userId === meId)?.amountCents ?? 0;
}

/**
 * The Done list's line for a handled purchase (card `web-capture-added`): "Added to Apartment ·
 * yours $27.09", "Added to your spending", "Added with its emailed receipt", "Added to Lisbon ·
 * yours $103.15" with the trip's amount under the purchase's, or "Discarded".
 */
export function wentLine(
  item: Pick<PurchaseInboxItem, "outcome" | "householdId" | "currency">,
  context: {
    entry?: Pick<Transaction, "title" | "total" | "share" | "receipt"> | undefined;
    household?: Pick<Household, "name" | "currency" | "trip"> | undefined;
    expense?: Pick<SharedExpense, "title" | "totalCents" | "splits" | "home"> | undefined;
    meId?: string | undefined;
    home: string;
    money: (amount: number, currency: string) => string;
  },
): WentLine {
  const { entry, household, expense, meId, home, money } = context;
  if (item.outcome === "discarded") return { icon: "trash", text: "Discarded", detail: null, under: null, discarded: true };
  if (item.householdId) {
    const name = household?.name ?? "a shared expense";
    const share = expense && household ? myHomeShare(expense, household.currency, meId, home) : null;
    const under = expense && household && household.currency !== item.currency ? money(expense.totalCents, household.currency) : null;
    const text = item.outcome === "attached" ? `Attached to ${expense?.title ?? "an expense"} in ${name}` : `Added to ${name}`;
    return { icon: household?.trip ? "airplane" : "people", text, detail: share === null ? null : `· yours ${money(share, home)}`, under, discarded: false };
  }
  if (item.outcome === "attached") return { icon: "link", text: `Attached to ${entry?.title ?? "an entry"}`, detail: null, under: null, discarded: false };
  if (entry?.receipt) return { icon: "link", text: "Added with its emailed receipt", detail: null, under: null, discarded: false };
  const split = entry && entry.share < entry.total ? `· yours ${money(entry.share, home)}` : null;
  return { icon: "person-add", text: "Added to your spending", detail: split, under: null, discarded: false };
}

/** The Done list's groups by the day each purchase was handled: Today, Yesterday, then Earlier. */
export function doneGroups<T extends Pick<PurchaseInboxItem, "resolvedAt" | "capturedAt">>(items: readonly T[], now = Date.now()): { label: string; items: T[] }[] {
  const day = (at: number) => {
    const date = new Date(at);
    return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime();
  };
  const today = day(now);
  const yesterday = day(new Date(today).setDate(new Date(today).getDate() - 1));
  const groups = new Map<string, T[]>([
    ["Today", []],
    ["Yesterday", []],
    ["Earlier", []],
  ]);
  for (const item of items) {
    const when = day(item.resolvedAt ?? item.capturedAt);
    groups.get(when >= today ? "Today" : when === yesterday ? "Yesterday" : "Earlier")?.push(item);
  }
  return [...groups].filter(([, list]) => list.length).map(([label, list]) => ({ label, items: list }));
}
