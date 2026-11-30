import { householdReceipt, receiptCsv, type Receipt, type ReceiptExpense, type ReceiptInput, type ReceiptMember, type ReceiptTransfer } from "@domain/receipt.ts";
import { minorUnits } from "@domain/currency.ts";
import type { HouseholdDetail, HouseholdMember, Reimbursement, SharedExpense } from "../../api/schemas";
import { formatCents } from "../../design/Money";
import { formatMinor } from "../entries/currency";
import { FORMER_MEMBER, isCurrent, monthEnd, monthLabel, shortDate } from "../households/model";

/**
 * The household and trip receipt (MAZ-296; cards `web-household-receipt`, `web-trip-receipt`,
 * `web-household-receipt-empty`, `web-receipt-print`). The numbers come from the shared rule
 * (`householdReceipt` in apps/web/src/domain/receipt.ts); this file only words them as the till
 * receipt prints them, as rows that the dialog, the print view, the image and the PDF all draw the
 * same way. A receipt names people ("Max"), never "You": it's made to be shared. It never carries
 * notes, receipt files or accounts.
 */

export type ReceiptRow =
  | { kind: "logo" }
  | { kind: "name"; text: string }
  | { kind: "kind"; text: string }
  | { kind: "period"; text: string }
  | { kind: "rule"; double?: boolean }
  | { kind: "kv"; left: string; right: string; indent?: boolean; bold?: boolean }
  | { kind: "line"; date: string; title: string; amount: string; sub: string }
  | { kind: "total"; left: string; right: string }
  | { kind: "heading"; text: string }
  | { kind: "empty"; title: string; detail: string }
  | { kind: "center"; text: string }
  | { kind: "thanks" }
  | { kind: "barcode" }
  | { kind: "code"; text: string }
  | { kind: "small"; lines: string[] }
  | { kind: "bar"; name: string; amount: string; percent: number }
  | { kind: "grid"; cells: [string, string, string, string]; head?: boolean };

export type Slip = { part: "receipt" | "subtotals"; rows: ReceiptRow[] };

export interface ReceiptSource {
  detail: HouseholdDetail;
  expenses: readonly SharedExpense[];
  reimbursements: readonly Reimbursement[];
  /** A household's month; null for a whole trip. */
  month: string | null;
  /** When it was printed. */
  now: Date;
}

export interface ReceiptDocument {
  receipt: Receipt;
  input: ReceiptInput;
  /** "Apartment". */
  name: string;
  /** "apartment-2026-11" or "lisbon": the files' name without the extension. */
  file: string;
  /** "November 2026" or "Nov 12–19, 2026": the print view's page footer. */
  title: string;
  /** The period as the card's side panel words it ("Whole trip · Nov 12–19, 2026"). */
  period: string;
  empty: boolean;
  receiptSlip: Slip;
  subtotalsSlip: Slip;
}

const FIRST = /^\S+/;

/**
 * The names the receipt prints: a member's first name ("Max" for Max Falicoff), else their email's
 * local part; "Former member" for a deleted account. When two members would share a first name,
 * both keep their whole name, so the receipt never reads ambiguously.
 */
export function receiptMembers(members: readonly HouseholdMember[]): ReceiptMember[] {
  const full = (member: HouseholdMember) => (member.deleted ? FORMER_MEMBER : (member.displayName?.trim() || member.email.split("@")[0] || member.email));
  const short = (member: HouseholdMember) => (member.deleted ? FORMER_MEMBER : (FIRST.exec(full(member))?.[0] ?? full(member)));
  const counts = new Map<string, number>();
  for (const member of members) if (!member.deleted) counts.set(short(member), (counts.get(short(member)) ?? 0) + 1);
  return members.map((member) => ({ userId: member.userId, name: (counts.get(short(member)) ?? 0) > 1 ? full(member) : short(member) }));
}

/** An API shared expense as the shared rule reads it: no notes, receipts or accounts. */
export function receiptExpense(expense: SharedExpense): ReceiptExpense {
  return {
    id: expense.id,
    date: expense.date,
    title: expense.title,
    totalCents: expense.totalCents,
    payerUserId: expense.payerUserId,
    splits: expense.splits.map((split) => ({ userId: split.userId, amountCents: split.amountCents })),
    category: { name: expense.category.name },
    ...(expense.originalAmount !== undefined && expense.originalCurrency ? { originalAmount: expense.originalAmount, originalCurrency: expense.originalCurrency, rate: expense.rate ?? "" } : {}),
  };
}

/** The receipt's own amounts: grouped, with the currency's decimals and no symbol ("2,900.00", "13,700"). */
export function amountText(minor: number, currency: string, signed = false): string {
  const units = minorUnits(currency);
  const text = new Intl.NumberFormat("en-CA", { minimumFractionDigits: units, maximumFractionDigits: units }).format(Math.abs(minor) / 10 ** units);
  if (!signed || minor === 0) return minor < 0 ? `\u2212${text}` : text;
  return minor > 0 ? `+${text}` : `\u2212${text}`;
}

const pad = (value: number) => String(value).padStart(2, "0");
const utc = (date: string) => {
  const [year = 2000, month = 1, day = 1] = date.split("-").map(Number);
  return new Date(Date.UTC(year, month - 1, day));
};

/** "NOV 01": a line's date. */
export function lineDate(date: string): string {
  return `${utc(date).toLocaleDateString("en-CA", { month: "short", timeZone: "UTC" }).replace(".", "").toUpperCase()} ${date.slice(8, 10)}`;
}

/** "Nov 12–19, 2026", "Aug 30 – Sep 2, 2026" or "Dec 28, 2026 – Jan 3, 2027". */
export function tripPeriod(start: string, end: string): string {
  const year = (date: string) => date.slice(0, 4);
  if (start === end) return `${shortDate(start)}, ${year(start)}`;
  if (year(start) !== year(end)) return `${shortDate(start)}, ${year(start)} – ${shortDate(end)}, ${year(end)}`;
  if (start.slice(0, 7) === end.slice(0, 7)) return `${shortDate(start)}–${String(Number(end.slice(8, 10)))}, ${year(start)}`;
  return `${shortDate(start)} – ${shortDate(end)}, ${year(start)}`;
}

/** "November 1–30, 2026". */
export function monthPeriod(month: string): string {
  const [name = "", year = ""] = monthLabel(month).split(" ");
  return `${name} 1–${String(Number(monthEnd(month).slice(8, 10)))}, ${year}`;
}

/** "SUN 29 NOV 2026" and "9:41 PM", in the browser's own time zone. */
export function stamp(now: Date): [string, string] {
  const weekday = now.toLocaleDateString("en-US", { weekday: "short" }).toUpperCase();
  const month = now.toLocaleDateString("en-US", { month: "short" }).toUpperCase();
  const time = now.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" }).replace(/\u202f/g, " ");
  return [`${weekday} ${pad(now.getDate())} ${month} ${String(now.getFullYear())}`, time];
}

/** "apartment-2026-11": lower case letters and digits, accents dropped, words joined by dashes. */
export function fileName(name: string, month: string | null): string {
  const slug = name.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "receipt";
  return month ? `${slug}-${month}` : slug;
}

/** "LIS 2026 11": the receipt's code under the barcode, from the name's first three letters and the month. */
export function receiptCode(name: string, month: string): string {
  const letters = name.normalize("NFKD").replace(/[^A-Za-z0-9]/g, "").toUpperCase();
  const code = letters.slice(0, 3).padEnd(3, "X");
  return `${code} ${month.slice(0, 4)} ${month.slice(5, 7)}`;
}

export function receiptDocument({ detail, expenses, reimbursements, month, now }: ReceiptSource): ReceiptDocument {
  const { household } = detail;
  const trip = household.trip;
  const members = receiptMembers(detail.members);
  const transfers: ReceiptTransfer[] = reimbursements.map((item) => ({ fromUserId: item.fromUserId, toUserId: item.toUserId, amountCents: item.amountCents, month: item.month }));
  const input: ReceiptInput = { currency: household.currency, members, expenses: expenses.map(receiptExpense), reimbursements: transfers, ...(month ? { month } : {}) };
  const receipt = householdReceipt(input);
  const name = (userId: string) => members.find((member) => member.userId === userId)?.name ?? FORMER_MEMBER;
  const currency = household.currency;
  const byId = new Map(expenses.map((expense) => [expense.id, expense]));
  const tripDates = trip ? tripPeriod(trip.startDate, trip.endDate) : "";
  const period = month ? monthPeriod(month) : `${tripDates} · whole trip`;
  const [day, time] = stamp(now);
  const current = detail.members.filter(isCurrent).map((member) => name(member.userId));
  const codeMonth = month ?? trip?.startDate.slice(0, 7) ?? `${String(now.getFullYear())}-${pad(now.getMonth() + 1)}`;
  const kind = trip ? "Trip receipt" : "Household receipt";
  const head = (title: string): ReceiptRow[] => [
    { kind: "logo" },
    { kind: "name", text: household.name },
    { kind: "kind", text: title.toUpperCase() },
    { kind: "period", text: period.toUpperCase() },
    { kind: "rule" },
    { kind: "kv", left: day, right: time },
    { kind: "kv", left: current.join(" · "), right: currency },
    { kind: "rule" },
  ];
  const empty = receipt.lines.length === 0;
  const lines: ReceiptRow[] = empty
    ? [{ kind: "empty", title: "NO SHARED EXPENSES", detail: month ? `in ${monthLabel(month)}` : "on this trip yet" }]
    : receipt.lines.map((line) => {
        const expense = byId.get(line.expenseId);
        const parts = [
          ...(line.original ? [formatMinor(line.original.amount, line.original.currency, currency)] : []),
          `${name(line.payerUserId)} paid`,
          ...(line.evenSplit ? [] : [expense?.splitMode === "percent" ? "by percent" : "by amount"]),
        ];
        return { kind: "line", date: lineDate(line.date), title: line.title, amount: amountText(line.amountCents, currency), sub: parts.join(" · ") };
      });
  const count = receipt.lines.length;
  const settleTitle = month ? `SETTLE UP · ${shortDate(monthEnd(month)).toUpperCase()}` : "SETTLE UP · WHOLE TRIP";
  const receiptRows: ReceiptRow[] = [
    ...head(kind),
    ...lines,
    { kind: "rule" },
    { kind: "kv", left: `${String(count)} ${count === 1 ? "ITEM" : "ITEMS"}`, right: currency },
    { kind: "rule", double: true },
    { kind: "total", left: "TOTAL", right: formatCents(receipt.totalCents, currency) },
    { kind: "rule", double: true },
    ...(receipt.shares.length
      ? [{ kind: "rule" } as const, { kind: "heading", text: "EACH MEMBER'S SHARE" } as const, ...receipt.shares.map((share): ReceiptRow => ({ kind: "kv", left: name(share.userId), right: amountText(share.amountCents, currency), indent: true }))]
      : []),
    { kind: "rule" },
    ...(receipt.settle.length
      ? [{ kind: "heading", text: settleTitle } as const, ...receipt.settle.map((item): ReceiptRow => ({ kind: "kv", left: `${name(item.fromUserId)} pays ${name(item.toUserId)}`, right: amountText(item.amountCents, currency), indent: true }))]
      : [{ kind: "center", text: "Nothing to settle" } as const]),
    { kind: "rule" },
    { kind: "thanks" },
    { kind: "barcode" },
    { kind: "code", text: receiptCode(household.name, codeMonth) },
    { kind: "small", lines: ["Penny records who paid.", "It never moves money."] },
  ];
  const subtotalsRows: ReceiptRow[] = [
    ...head("Subtotals"),
    { kind: "heading", text: "BY CATEGORY" },
    ...receipt.categories.map((category): ReceiptRow => ({ kind: "bar", name: category.name, amount: amountText(category.amountCents, currency), percent: category.percent })),
    { kind: "rule" },
    { kind: "heading", text: "BY PERSON" },
    { kind: "grid", cells: ["", "PAID", "SHARE", "NET"], head: true },
    ...receipt.people.map((person): ReceiptRow => ({ kind: "grid", cells: [name(person.userId), amountText(person.paidCents, currency), amountText(person.shareCents, currency), amountText(person.netCents, currency, true)] })),
    { kind: "rule" },
    { kind: "kv", left: "TOTAL", right: formatCents(receipt.totalCents, currency), bold: true },
    { kind: "small", lines: [`Subtotals in ${currency}, the ${trip ? "trip's" : "household's"} currency.`, "Net is paid minus share."] },
  ];
  return {
    receipt,
    input,
    name: household.name,
    file: fileName(household.name, month),
    title: month ? monthLabel(month) : tripDates,
    period: month ? monthLabel(month) : `Whole trip · ${tripDates}`,
    empty,
    receiptSlip: { part: "receipt", rows: receiptRows },
    subtotalsSlip: { part: "subtotals", rows: subtotalsRows },
  };
}

/** The months a household's receipt can print, newest first: from the month it started to this one. */
export function receiptMonths(createdAt: number, current: string): string[] {
  const start = new Date(createdAt);
  const first = `${String(start.getFullYear())}-${pad(start.getMonth() + 1)}`;
  const months: string[] = [];
  let [year = 2000, number = 1] = current.split("-").map(Number);
  while (months.length < 600) {
    const month = `${String(year)}-${pad(number)}`;
    months.push(month);
    if (month <= first) break;
    number -= 1;
    if (number === 0) {
      number = 12;
      year -= 1;
    }
  }
  return months;
}

/** The Excel file (the entries CSV's format, `receiptCsv`). */
export function csvFile(document: ReceiptDocument): Blob {
  return new Blob([receiptCsv(document.input)], { type: "text/csv;charset=utf-8" });
}
