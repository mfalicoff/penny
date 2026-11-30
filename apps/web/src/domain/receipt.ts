import { minorUnits, type ForeignAmount } from "./currency.ts";
import {
  calculateMonthlyBalances,
  calculateTripBalances,
  suggestReimbursements,
  type HouseholdSplit,
  type SuggestedReimbursement,
} from "./households.ts";

// The household and trip receipt (MAZ-296): a till receipt of a household's month or a whole
// shared trip, computed on the device from the expenses and reimbursements the apps already read
// (the month recap, or the trip's expenses and its whole-trip settlement). Golden cases:
// contracts/fixtures/receipt.json; the Swift port is PennyDomain's `HouseholdReceipt`.
//
// All amounts are integers in the household's (or trip's) currency minor units. The receipt never
// carries notes, receipt files or accounts: its input has none of them.

export type ReceiptMember = { userId: string; name: string };

export type ReceiptExpense = {
  id: string;
  date: string;
  title: string;
  totalCents: number;
  payerUserId: string;
  splits: HouseholdSplit[];
  category: { name: string };
  deletedAt?: string;
} & Partial<Pick<ForeignAmount, "originalAmount" | "originalCurrency" | "rate">>;

export type ReceiptTransfer = { fromUserId: string; toUserId: string; amountCents: number; month?: string };

export type ReceiptInput = {
  /** The household's or trip's currency. */
  currency: string;
  /** Members in the order they're shown (the household's own order). */
  members: ReceiptMember[];
  expenses: ReceiptExpense[];
  /** Recorded reimbursements, so Settle up says what's still owed. */
  reimbursements: ReceiptTransfer[];
  /** A household's month (YYYY-MM); absent for a whole trip. */
  month?: string;
};

export type ReceiptLine = {
  expenseId: string;
  date: string;
  title: string;
  amountCents: number;
  payerUserId: string;
  /** Every share is within a cent of the others: printed without a split note. */
  evenSplit: boolean;
  /** The amount paid in another currency, when it differs from the receipt's. */
  original?: { amount: number; currency: string };
};

export type ReceiptCategory = { name: string; amountCents: number; percent: number };
export type ReceiptPerson = { userId: string; paidCents: number; shareCents: number; netCents: number };

export type Receipt = {
  currency: string;
  month: string | null;
  lines: ReceiptLine[];
  totalCents: number;
  /** Each member's share of the total, in member order; members with no share are left out. */
  shares: HouseholdSplit[];
  /** The suggested payments still owed after recorded reimbursements (empty when even). */
  settle: SuggestedReimbursement[];
  /** The Subtotals page: by category, largest first (ties by name). */
  categories: ReceiptCategory[];
  /** The Subtotals page: by person, in member order. Net is paid minus share. */
  people: ReceiptPerson[];
};

const monthPattern = /^\d{4}-(0[1-9]|1[0-2])$/;

/** Whole percent, half away from zero; 0 when the total is 0. */
function percentOf(part: number, whole: number): number {
  if (whole === 0) return 0;
  return Math.floor((part * 200 + whole) / (whole * 2));
}

/** The members in display order, then anyone else (a former member) by id. */
function orderedIds(members: ReceiptMember[], ids: Iterable<string>): string[] {
  const known = members.map((member) => member.userId);
  const others = [...new Set(ids)].filter((id) => !known.includes(id)).sort();
  return [...known, ...others];
}

export function householdReceipt(input: ReceiptInput): Receipt {
  const month = input.month ?? null;
  if (month !== null && !monthPattern.test(month)) throw new Error("Use a YYYY-MM month.");
  const live = input.expenses
    .filter((expense) => !expense.deletedAt && (month === null || expense.date.slice(0, 7) === month))
    .sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : a.title < b.title ? -1 : a.title > b.title ? 1 : a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
  const transfers = input.reimbursements
    .filter((item) => month === null || item.month === undefined || item.month === month)
    .map((item, index) => ({ ...item, id: `r${String(index)}`, householdId: "", month: month ?? item.month ?? "0000-01" }));
  const balances = month === null
    ? calculateTripBalances(live, transfers)
    : calculateMonthlyBalances(month, live, transfers);

  const paid = new Map<string, number>();
  const share = new Map<string, number>();
  const byCategory = new Map<string, number>();
  const add = (map: Map<string, number>, key: string, value: number) => map.set(key, (map.get(key) ?? 0) + value);
  let totalCents = 0;
  const lines: ReceiptLine[] = live.map((expense) => {
    totalCents += expense.totalCents;
    add(paid, expense.payerUserId, expense.totalCents);
    add(byCategory, expense.category.name, expense.totalCents);
    for (const split of expense.splits) add(share, split.userId, split.amountCents);
    const amounts = expense.splits.map((split) => split.amountCents);
    const line: ReceiptLine = {
      expenseId: expense.id,
      date: expense.date,
      title: expense.title,
      amountCents: expense.totalCents,
      payerUserId: expense.payerUserId,
      evenSplit: amounts.length === 0 || Math.max(...amounts) - Math.min(...amounts) <= 1,
    };
    if (expense.originalAmount !== undefined && expense.originalCurrency && expense.originalCurrency !== input.currency) {
      line.original = { amount: expense.originalAmount, currency: expense.originalCurrency };
    }
    return line;
  });

  const ids = orderedIds(input.members, [...paid.keys(), ...share.keys()]);
  const people = ids
    .filter((id) => paid.has(id) || share.has(id))
    .map((userId) => {
      const paidCents = paid.get(userId) ?? 0;
      const shareCents = share.get(userId) ?? 0;
      return { userId, paidCents, shareCents, netCents: paidCents - shareCents };
    });
  const order = new Map(orderedIds(input.members, balances.map((item) => item.userId)).map((id, index) => [id, index]));
  const settle = suggestReimbursements(balances)
    .sort((a, b) => (order.get(a.fromUserId) ?? 0) - (order.get(b.fromUserId) ?? 0) || (order.get(a.toUserId) ?? 0) - (order.get(b.toUserId) ?? 0));
  return {
    currency: input.currency,
    month,
    lines,
    totalCents,
    shares: people.filter((person) => person.shareCents > 0).map((person) => ({ userId: person.userId, amountCents: person.shareCents })),
    settle,
    categories: [...byCategory]
      .map(([name, amountCents]) => ({ name, amountCents, percent: percentOf(amountCents, totalCents) }))
      .sort((a, b) => b.amountCents - a.amountCents || (a.name < b.name ? -1 : a.name > b.name ? 1 : 0)),
    people,
  };
}

/** "3926.15" from 392615 cents, "13700" yen, "1.234" dinars: the currency's decimals, no grouping. */
export function receiptAmount(minor: number, currency: string): string {
  const units = minorUnits(currency);
  const negative = minor < 0;
  const digits = String(Math.abs(minor)).padStart(units + 1, "0");
  const whole = units === 0 ? digits : digits.slice(0, -units);
  const text = units === 0 ? whole : `${whole}.${digits.slice(-units)}`;
  return negative ? `-${text}` : text;
}

/** A CSV cell as the entries CSV writes it: formula-safe, then quoted when it must be (RFC 4180). */
export function csvCell(value: string): string {
  const text = /^[=+\-@\t\r]/.test(value) ? `'${value}` : value;
  return /[",\r\n]/.test(text) ? `"${text.replaceAll("\"", "\"\"")}"` : text;
}

/** The name the receipt prints for a member; "Former member" for anyone no longer listed. */
export function receiptName(members: ReceiptMember[], userId: string): string {
  return members.find((member) => member.userId === userId)?.name ?? "Former member";
}

/**
 * The receipt's Excel export: the entries CSV's format (a UTF-8 byte order mark, CRLF, RFC 4180,
 * formula-safe text, the currency's decimals) with one row per line, oldest first, and one share
 * column per member who has a share. Excel opens it as it is.
 */
export function receiptCsv(input: ReceiptInput): string {
  const receipt = householdReceipt(input);
  const live = new Map(input.expenses.map((expense) => [expense.id, expense]));
  const sharers = receipt.people.map((person) => person.userId);
  const header = [
    "Date", "Title", "Category", "Paid by", "Amount", "Currency", "Original amount", "Original currency", "Exchange rate",
    ...sharers.map((id) => `${receiptName(input.members, id)} share`),
  ];
  const rows = receipt.lines.map((line) => {
    const expense = live.get(line.expenseId);
    if (!expense) throw new Error(`Missing expense ${line.expenseId}.`);
    const shares = new Map(expense.splits.map((split) => [split.userId, split.amountCents]));
    return [
      line.date,
      line.title,
      expense.category.name,
      receiptName(input.members, line.payerUserId),
      receiptAmount(line.amountCents, receipt.currency),
      receipt.currency,
      line.original ? receiptAmount(line.original.amount, line.original.currency) : "",
      line.original?.currency ?? "",
      line.original ? (expense.rate ?? "") : "",
      ...sharers.map((id) => receiptAmount(shares.get(id) ?? 0, receipt.currency)),
    ];
  });
  return `\uFEFF${[header, ...rows].map((cells) => `${cells.map(csvCell).join(",")}\r\n`).join("")}`;
}
