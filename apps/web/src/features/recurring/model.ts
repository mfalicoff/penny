import type { LedgerChange } from "@domain/commands.ts";
import { suggestedRule, type RecurringSuggestion } from "@domain/suggestions.ts";
import { convertAmount, entryAmounts, minorUnits, normalizeRate, parseAmount, proportionHalfUp } from "@domain/currency.ts";
import type { ManualReason, RateLookup } from "../entries/currency";
import { dateKey, nextOccurrence, parseDate, recordedSplit, splitParticipants, uid, validDate, type Category, type Frequency, type Kind, type Ledger, type PaymentAccount, type Recurring } from "@domain/ledger.ts";
import type { CSSProperties } from "react";
import { tileStyle } from "../../design/categoryTint";
import type { IconName } from "../../design/Icon";
import { categoryIcon } from "../organize/model";

/**
 * Personal recurring schedules (MAZ-90): labels, upcoming dates and the schedule form's draft.
 * Recurrence itself (`nextOccurrence`, `materialize`, pause and remove) is the shared domain code;
 * this module only builds and describes rules. Dates are the browser's local calendar days
 * (`dateKey`), as in the native app.
 */

export const KIND_ORDER: Kind[] = ["income", "expense", "investment"];
export const KIND_HEADINGS: Record<Kind, string> = { income: "Income", expense: "Expenses", investment: "Investments" };
export const FREQUENCY_LABELS: Record<Frequency, string> = { weekly: "Weekly", monthly: "Monthly", yearly: "Yearly" };
/** The ledger's limits (src/validation/ledger.ts). */
export const MAX_SCHEDULES = 1000;
export const MAX_TITLE = 100;
export const MAX_NOTE = 1000;
export const LAST_DATE = "2100-12-31";

export type SplitMode = "full" | "equal" | "amount" | "percent";

/** Money tone per kind: expenses in the label color, income and investments with their color and word. */
export const TONE = { expense: "expense", income: "income", investment: "investment" } as const satisfies Record<Kind, string>;

/** A list row's amount as the card shows it: expenses with a minus, income with a plus, investments unsigned. */
export function rowAmount(kind: Kind, cents: number): { cents: number; signed?: true } {
  if (kind === "expense") return { cents: -cents, signed: true };
  if (kind === "income") return { cents, signed: true };
  return { cents };
}

/** Which recurring dialog is open. One at a time, so focus returns to the row (or New schedule) when it closes. */
export type ScheduleView =
  | { kind: "new" }
  | { kind: "suggestion"; suggestion: RecurringSuggestion }
  | { kind: "detail"; id: string }
  | { kind: "edit"; rule: Recurring }
  | { kind: "remove"; rule: Recurring };

/** Parses a ledger date at local noon and formats it, e.g. "Tue, Nov 18" (with the year: "Tue, Nov 18, 2026"). */
export function dayLabel(date: string, withYear = false): string {
  return parseDate(date).toLocaleDateString("en-CA", { weekday: "short", month: "short", day: "numeric", ...(withYear ? { year: "numeric" } : {}) });
}

export function shortDay(date: string): string {
  return parseDate(date).toLocaleDateString("en-CA", { month: "short", day: "numeric" });
}

export function ordinal(day: number): string {
  const tens = day % 100;
  if (tens >= 11 && tens <= 13) return `${String(day)}th`;
  return `${String(day)}${["th", "st", "nd", "rd"][day % 10] ?? "th"}`;
}

/** "Every week on Tuesday", "Every month on the 31st (the last day in shorter months)", "Every year on Mar 18". */
export function cadenceLabel(rule: Pick<Recurring, "frequency" | "nextDate" | "anchorDay">): string {
  if (rule.frequency === "weekly") return `Every week on ${parseDate(rule.nextDate).toLocaleDateString("en-CA", { weekday: "long" })}`;
  const short = rule.anchorDay > 28 ? " (the last day in shorter months)" : "";
  if (rule.frequency === "monthly") return `Every month on the ${ordinal(rule.anchorDay)}${short}`;
  const month = parseDate(rule.nextDate).toLocaleDateString("en-CA", { month: "short" });
  return `Every year on ${month} ${String(rule.anchorDay)}${short}`;
}

/** The rule's next `count` dates from `nextDate`, following the anchor-day rule; none past 2100. */
export function upcomingDates(rule: Pick<Recurring, "frequency" | "nextDate" | "anchorDay">, count = 3): string[] {
  const dates: string[] = [];
  let date = rule.nextDate;
  while (dates.length < count && date <= LAST_DATE) {
    dates.push(date);
    date = nextOccurrence(date, rule.frequency, rule.anchorDay);
  }
  return dates;
}

/** Where a paused rule would continue if resumed `today` (the shared `setScheduleActive` skips paused dates). */
export function resumeDate(rule: Pick<Recurring, "frequency" | "nextDate" | "anchorDay">, today = dateKey()): string {
  let date = rule.nextDate;
  while (date <= today) date = nextOccurrence(date, rule.frequency, rule.anchorDay);
  return date;
}

/** Days from `today` to `date`, both local calendar days. */
export function daysUntil(date: string, today = dateKey()): number {
  return Math.round((parseDate(date).getTime() - parseDate(today).getTime()) / 86_400_000);
}

/** "Renews soon" shows from this many days before a yearly schedule's next date, through the day itself (MAZ-290). */
export const RENEWS_SOON_DAYS = 7;

/**
 * Days until an active yearly schedule renews, while that is within the Renews soon window (0 on
 * the day); null for any other schedule or date. Monthly and weekly schedules never renew soon, and
 * a paused one doesn't until it is resumed. The native app's `Renewal.daysUntil` is the same rule.
 */
export function renewsSoonIn(rule: Pick<Recurring, "active" | "frequency" | "nextDate">, today = dateKey()): number | null {
  if (!rule.active || rule.frequency !== "yearly") return null;
  const days = daysUntil(rule.nextDate, today);
  return days >= 0 && days <= RENEWS_SOON_DAYS ? days : null;
}

export function relativeDay(date: string, today = dateKey()): string {
  const days = daysUntil(date, today);
  if (days === 0) return "today";
  if (days === 1) return "tomorrow";
  if (days > 1) return `in ${String(days)} days`;
  return days === -1 ? "yesterday" : `${String(-days)} days ago`;
}

/** Dates from `first` through `today` that saving a new schedule records at once (catch-up). */
export function datesDueBy(first: string, frequency: Frequency, anchorDay: number, today = dateKey()): string[] {
  const dates: string[] = [];
  for (let date = first; date <= today && dates.length < 1000; date = nextOccurrence(date, frequency, anchorDay)) dates.push(date);
  return dates;
}

/** The rules of one kind, active ones by next date, then paused ones by title. */
export function sortSchedules<T extends Pick<Recurring, "active" | "nextDate" | "title">>(rules: readonly T[]): T[] {
  return [...rules].sort((a, b) => {
    if (a.active !== b.active) return a.active ? -1 : 1;
    if (a.active) return a.nextDate.localeCompare(b.nextDate) || a.title.localeCompare(b.title);
    return a.title.localeCompare(b.title);
  });
}

/* ---------- the schedule form ---------- */

export interface ScheduleDraft {
  kind: Kind;
  title: string;
  amount: string;
  /** New schedules: the first date. Editing: the next date. */
  date: string;
  frequency: Frequency;
  categoryId: string;
  accountId: string;
  note: string;
  split: SplitMode;
  shareInput: string;
  /** Contract 2.8.0: the currency the schedule repeats in; null for the home currency. */
  currency: string | null;
  /** A rate the person typed, when none is known (rate fetching off and nothing used before). */
  rateInput: string | null;
}

export type DraftField = "title" | "amount" | "rate" | "date" | "categoryId" | "accountId" | "share" | "note";
export type DraftErrors = Partial<Record<DraftField, string>>;

// Amounts are typed with their currency's decimals (contract 2.7.0: none for JPY, three for KWD).
const toInput = (value: number, code: string) => {
  const units = minorUnits(code);
  return units === 0 ? String(value) : (value / 10 ** units).toFixed(units);
};

export function emptyDraft(ledger: Ledger, today = dateKey(), kind: Kind = "expense"): ScheduleDraft {
  return {
    kind,
    title: "",
    amount: "",
    date: today,
    frequency: "monthly",
    categoryId: ledger.categories.find((category) => category.kind === kind)?.id ?? "",
    accountId: "",
    note: "",
    split: "full",
    shareInput: "",
    currency: null,
    rateInput: null,
  };
}

/** The currency a draft is typed in. */
export const draftCurrency = (draft: Pick<ScheduleDraft, "currency">, home: string) => draft.currency ?? home;

/** A rule's amount in its own currency (contract 2.8.0), or null for a home-currency rule. */
export function foreignOfRule(rule: Pick<Recurring, "originalAmount" | "originalCurrency" | "rate">): { amount: number; currency: string; rate: string } | null {
  return rule.originalAmount !== undefined && rule.originalCurrency !== undefined && rule.rate !== undefined
    ? { amount: rule.originalAmount, currency: rule.originalCurrency, rate: rule.rate }
    : null;
}

export function draftFromRule(rule: Recurring, home: string): ScheduleDraft {
  const foreign = foreignOfRule(rule);
  return {
    kind: rule.kind,
    title: rule.title,
    amount: foreign ? toInput(foreign.amount, foreign.currency) : toInput(rule.total, home),
    date: rule.nextDate,
    frequency: rule.frequency,
    categoryId: rule.categoryId,
    accountId: rule.accountId ?? "",
    note: rule.note,
    ...splitDraft(rule, home),
    currency: foreign ? foreign.currency : null,
    rateInput: null,
  };
}

/**
 * The split fields that reopen a rule's share (the shared `recordedSplit`). A share typed as an
 * amount is in the rule's currency; it's read back at the share's proportion of the total.
 */
function splitDraft(rule: Recurring, home: string): Pick<ScheduleDraft, "split" | "shareInput"> {
  const split = recordedSplit(rule);
  const foreign = foreignOfRule(rule);
  const amount = foreign ? toInput(Math.round((rule.share * foreign.amount) / Math.max(1, rule.total)), foreign.currency) : toInput(rule.share, home);
  return { split, shareInput: split === "equal" ? String(rule.participants) : split === "amount" ? amount : "" };
}

interface Built {
  total: number;
  share: number;
  /** The people of an equal split (contract 2.2.0), else undefined. */
  participants: number | undefined;
  title: string;
  note: string;
  /** Contract 2.8.0: the amount in the schedule's own currency and the rate `total` is converted at. */
  foreign: { originalAmount: number; originalCurrency: string; rate: string } | undefined;
}

/**
 * Checks a draft against the ledger it will be saved to. Returns per-field messages, or the
 * amounts and trimmed text. `editing` is the rule being edited: its next date must be today or
 * later, so editing never re-records past dates; a new schedule may start in the past and records
 * the dates it missed when it is saved. A schedule in another currency (contract 2.8.0) is
 * converted at `rate`: the latest rate, or the last one used for that currency when rates aren't
 * fetched; a rate the person typed (`rateInput`) wins.
 */
export function checkDraft(draft: ScheduleDraft, ledger: Ledger, today = dateKey(), editing?: Recurring, rate: string | null = null): { errors: DraftErrors; built?: Built } {
  const errors: DraftErrors = {};
  const title = draft.title.trim();
  if (!title) errors.title = "Add a name for this schedule.";
  else if (title.length > MAX_TITLE) errors.title = `Use up to ${String(MAX_TITLE)} characters for the name.`;
  const home = ledger.currency;
  const code = draftCurrency(draft, home);
  const foreign = code !== home;
  let total: number | null = null;
  let originalAmount = 0;
  let converted: string | null = null;
  if (foreign) {
    if (draft.rateInput !== null) {
      try {
        converted = normalizeRate(draft.rateInput);
      } catch (error) {
        errors.rate = error instanceof Error ? error.message : "Enter the exchange rate.";
      }
    } else if (rate) converted = rate;
    else errors.rate = "Enter the exchange rate.";
  }
  try {
    originalAmount = parseAmount(draft.amount, code);
    if (!originalAmount) errors.amount = "Enter an amount greater than zero.";
    else if (!foreign) total = originalAmount;
    else if (converted) total = entryAmounts({ amount: draft.amount, currency: code, home, rate: converted, mode: "full", split: "" }).total;
  } catch (error) {
    errors.amount = error instanceof Error ? error.message : "Enter an amount.";
  }
  if (!validDate(draft.date)) errors.date = "Choose a valid date between 2000 and 2100.";
  else if (editing && draft.date < today && draft.date !== editing.nextDate) errors.date = "Choose today or a later date. Past entries aren't recorded again.";
  if (!ledger.categories.some((category) => category.id === draft.categoryId && category.kind === draft.kind)) errors.categoryId = "Choose a category.";
  if (draft.accountId && !ledger.accounts.some((account) => account.id === draft.accountId)) errors.accountId = "This account was removed on another device. Choose another account.";
  const note = draft.note.trim();
  if (note.length > MAX_NOTE) errors.note = `Use up to ${String(MAX_NOTE)} characters for the note.`;
  let share = total ?? 0;
  const split = draft.kind === "expense" ? draft.split : "full";
  if (total && !errors.amount && split !== "full") {
    try {
      share = entryAmounts({ amount: draft.amount, currency: code, home, rate: converted ?? undefined, mode: draft.split, split: draft.shareInput }).share;
    } catch (error) {
      errors.share = error instanceof Error ? error.message : "Enter your share.";
    }
  }
  if (!editing && ledger.recurring.length >= MAX_SCHEDULES) errors.title = `You can have up to ${String(MAX_SCHEDULES)} schedules. Remove one first.`;
  if (Object.keys(errors).length || total === null) return { errors };
  return {
    errors,
    built: {
      total, share, participants: splitParticipants(split, draft.shareInput), title, note,
      foreign: foreign && converted ? { originalAmount, originalCurrency: code, rate: converted } : undefined,
    },
  };
}

/** A new rule from a checked draft: anchored on the first date's day, starting on that date. */
export function newRule(draft: ScheduleDraft, built: Built, id = uid()): Recurring {
  return {
    id,
    title: built.title,
    kind: draft.kind,
    total: built.total,
    share: built.share,
    ...(built.participants !== undefined ? { participants: built.participants } : {}),
    categoryId: draft.categoryId,
    ...(draft.accountId ? { accountId: draft.accountId } : {}),
    ...built.foreign,
    date: draft.date,
    note: built.note,
    frequency: draft.frequency,
    nextDate: draft.date,
    anchorDay: parseDate(draft.date).getDate(),
    active: true,
  };
}

/**
 * The edited rule (as `buildSchedule` in the domain and the native app): the first date never changes, moving the
 * next date re-anchors on the new day, keeping it keeps the anchor (a rule on the 31st stays on the
 * 31st after February). Clearing the account removes it. Recorded occurrences are not touched.
 */
export function editedRule(original: Recurring, draft: ScheduleDraft, built: Built): Recurring {
  const rest: Recurring = { ...original };
  delete rest.accountId;
  delete rest.participants;
  delete rest.originalAmount;
  delete rest.originalCurrency;
  delete rest.rate;
  return {
    ...rest,
    title: built.title,
    kind: draft.kind,
    total: built.total,
    share: built.share,
    ...(built.participants !== undefined ? { participants: built.participants } : {}),
    categoryId: draft.categoryId,
    ...(draft.accountId ? { accountId: draft.accountId } : {}),
    ...built.foreign,
    note: built.note,
    frequency: draft.frequency,
    nextDate: draft.date,
    // Keep the anchor only when neither the date nor the cadence changed: a weekly rule moved to monthly
    // on Nov 17 repeats on the 17th, not on the day the weekly rule started.
    anchorDay: draft.date === original.nextDate && draft.frequency === original.frequency ? original.anchorDay : parseDate(draft.date).getDate(),
  };
}

/**
 * Adds a schedule. The engine materializes after every save, so dates from the first date through
 * today are recorded at once with occurrence ids `{ruleId}:{date}`, and later ones on their day.
 * Checked again against the ledger it lands on, which may have changed on another device.
 */
export function addSchedule(rule: Recurring): LedgerChange {
  return (ledger) => {
    if (rule.accountId !== undefined && !ledger.accounts.some((account) => account.id === rule.accountId))
      throw new Error("This payment account was removed on another device. Choose another account.");
    if (!ledger.categories.some((category) => category.id === rule.categoryId && category.kind === rule.kind))
      throw new Error("This category was removed on another device. Choose another category.");
    if (ledger.recurring.length >= MAX_SCHEDULES) throw new Error(`You can have up to ${String(MAX_SCHEDULES)} schedules. Remove one first.`);
    if (ledger.recurring.some((item) => item.id === rule.id)) return ledger;
    return { ...ledger, recurring: [...ledger.recurring, rule] };
  };
}

export const categoryOf = (ledger: Ledger, id: string): Category | undefined => ledger.categories.find((category) => category.id === id);
export const accountOf = (ledger: Ledger, id: string | undefined): PaymentAccount | undefined => (id ? ledger.accounts.find((account) => account.id === id) : undefined);

/**
 * A schedule row's tile, as on the cards (`iphone-recurring`, `iphone-schedule-detail`): an
 * expense shows its category's glyph on the category's color; income an arrow down on income
 * green; an investment the trend line on investment indigo (iOS `ScheduleText.tileSymbol`).
 */
export function scheduleTile(kind: Kind, category: { id?: string; icon?: string; color?: string } | undefined): { icon: IconName; style: CSSProperties } {
  const style = tileStyle({ id: category?.id, color: category?.color, entryKind: kind });
  if (kind === "income") return { icon: "arrow-down", style };
  if (kind === "investment") return { icon: "trending-up", style };
  return { icon: categoryIcon(category?.icon ?? ""), style };
}

/* ---------- suggestions (MAZ-290) ---------- */

/**
 * A suggestion's cadence, as the cards word it (`web-recurring-suggested`): "Every month, around
 * the 3rd", "Every week, on Wednesdays", "Every year, around Mar 18". "Around", because the
 * entries Penny matched weren't all on the same day.
 */
export function suggestionCadence(suggestion: Pick<RecurringSuggestion, "frequency" | "nextDate" | "anchorDay">): string {
  if (suggestion.frequency === "weekly") return `Every week, on ${parseDate(suggestion.nextDate).toLocaleDateString("en-CA", { weekday: "long" })}s`;
  if (suggestion.frequency === "monthly") return `Every month, around the ${ordinal(suggestion.anchorDay)}`;
  return `Every year, around ${parseDate(suggestion.nextDate).toLocaleDateString("en-CA", { month: "short" })} ${String(suggestion.anchorDay)}`;
}

/** "Seen 4 times since Aug 3" (with the year when the first entry is from another year than `today`). */
export function seenLabel(suggestion: Pick<RecurringSuggestion, "count" | "firstDate">, today = dateKey()): string {
  const since = suggestion.firstDate.slice(0, 4) === today.slice(0, 4) ? shortDay(suggestion.firstDate) : `${shortDay(suggestion.firstDate)}, ${suggestion.firstDate.slice(0, 4)}`;
  return `Seen ${String(suggestion.count)} times since ${since}`;
}

/** The schedule form, filled in from a suggestion (`web-schedule-suggested`): the rule `suggestedRule` would save. */
export function draftFromSuggestion(suggestion: RecurringSuggestion, home: string): ScheduleDraft {
  return draftFromRule(suggestedRule(suggestion, "suggested"), home);
}

/**
 * The rule accepting a suggestion saves from its checked draft. It keeps the suggestion's anchor
 * day while the date and cadence are the suggested ones (a schedule around the 31st stays on the
 * 31st after a short month); a date or cadence changed in the form anchors on the new date, as a
 * new schedule does.
 */
export function acceptedRule(suggestion: RecurringSuggestion, draft: ScheduleDraft, built: Built, id = uid()): Recurring {
  const rule = newRule(draft, built, id);
  return draft.date === suggestion.nextDate && draft.frequency === suggestion.frequency ? { ...rule, anchorDay: suggestion.anchorDay } : rule;
}

/* ---------- schedules in another currency (contract 2.8.0) ---------- */

/**
 * The rate a schedule in another currency is saved with, and what its Rate row says
 * (`web-schedule-form-currency`): the latest rate the server has ("On each entry's date", since
 * each entry it records gets the rate for its own date); with no rate to look up, the last rate
 * used for that currency (what its entries will use, provisionally; owner decision 2026-11-28);
 * with none either, a rate the person types.
 */
export type ScheduleRate =
  | { kind: "loading" }
  | { kind: "latest"; rate: string; source: string | null }
  | { kind: "last"; rate: string; reason: ManualReason }
  | { kind: "typed"; reason: ManualReason };

export function scheduleRate(lookup: RateLookup, lastRate: string | null): ScheduleRate {
  if (lookup.state === "rate") return { kind: "latest", rate: lookup.rate.rate, source: lookup.rate.source };
  if (lookup.state === "loading") return { kind: "loading" };
  return lastRate ? { kind: "last", rate: lastRate, reason: lookup.reason } : { kind: "typed", reason: lookup.reason };
}

/** The rate `checkDraft` converts with for `rate` (a typed one is the draft's own `rateInput`). */
export const rateToSave = (rate: ScheduleRate): string | null => (rate.kind === "latest" || rate.kind === "last" ? rate.rate : null);

/**
 * What a schedule in another currency shows (`web-recurring-currencies`): your share in its own
 * currency ("−US$10.99", leading, since the home amount of entries not yet recorded isn't known),
 * and that share in the home currency at `latest` (the rate an entry recorded today starts with),
 * "≈ $15.10 today". Null for a home-currency schedule.
 */
export function foreignShare(rule: Pick<Recurring, "total" | "share" | "originalAmount" | "originalCurrency" | "rate">, home: string, latest: string | null): { amount: number; currency: string; today: number } | null {
  const foreign = foreignOfRule(rule);
  if (!foreign) return null;
  const whole = rule.share === rule.total;
  const amount = whole ? foreign.amount : proportionHalfUp(rule.share, rule.total, foreign.amount);
  return { amount, currency: foreign.currency, today: convertAmount(amount, foreign.currency, latest ?? foreign.rate, home) };
}
