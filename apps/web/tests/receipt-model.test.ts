import { describe, expect, it } from "vitest";
import type { HouseholdDetail, HouseholdMember, Reimbursement, SharedExpense } from "../src/api/schemas";
import { amountText, fileName, lineDate, monthPeriod, receiptCode, receiptDocument, receiptMembers, receiptMonths, stamp, tripPeriod, type ReceiptRow } from "../src/features/receipt/model";
import { pdfDocument } from "../src/features/receipt/pdf";

// MAZ-296: the receipt's wording (the numbers are the shared rule's, golden-tested in
// tests/domain/receipt.test.ts) and the PDF writer. Synthetic people and amounts only.

const member = (userId: string, displayName: string | undefined, extra: Partial<HouseholdMember> = {}): HouseholdMember => ({
  userId,
  email: `${userId}@example.test`,
  joinedAt: 0,
  ...(displayName ? { displayName } : {}),
  ...extra,
});

const expense = (id: string, date: string, title: string, totalCents: number, payerUserId: string, splits: [string, number][], extra: Partial<SharedExpense> = {}): SharedExpense => ({
  id,
  householdId: "h",
  title,
  date,
  totalCents,
  payerUserId,
  splitMode: "equal",
  category: { name: "Home", icon: "home-outline", color: "#4F86E8" },
  note: "Private note",
  splits: splits.map(([userId, amountCents]) => ({ userId, amountCents })),
  revision: 1,
  createdBy: payerUserId,
  createdAt: 0,
  updatedBy: payerUserId,
  updatedAt: 0,
  payments: [],
  paymentsClosed: false,
  ...extra,
});

const detail = (trip?: { startDate: string; endDate: string }): HouseholdDetail => ({
  household: { id: "h", name: "Apartment", currency: "CAD", creatorId: "max", createdAt: 0, memberCount: 3, ...(trip ? { trip } : {}) },
  members: [member("max", "Max Falicoff"), member("mira", "Mira Ito"), member("jo", undefined), member("gone", undefined, { deleted: true, leftAt: 1 })],
});

const texts = (rows: readonly ReceiptRow[]) => rows.map((row) => JSON.stringify(row)).join("\n");

describe("receipt wording", () => {
  it("names members by first name, keeps whole names when two share one, and never says You", () => {
    expect(receiptMembers(detail().members).map((item) => item.name)).toEqual(["Max", "Mira", "jo", "Former member"]);
    expect(receiptMembers([member("a", "Sam Kim"), member("b", "Sam Lee")]).map((item) => item.name)).toEqual(["Sam Kim", "Sam Lee"]);
  });

  it("writes dates, periods, amounts, codes and file names as the receipt prints them", () => {
    expect(lineDate("2026-11-01")).toBe("NOV 01");
    expect(monthPeriod("2026-11")).toBe("November 1–30, 2026");
    expect(monthPeriod("2028-02")).toBe("February 1–29, 2028");
    expect(tripPeriod("2026-11-12", "2026-11-19")).toBe("Nov 12–19, 2026");
    expect(tripPeriod("2026-08-30", "2026-09-02")).toBe("Aug 30 – Sep 2, 2026");
    expect(tripPeriod("2026-12-28", "2027-01-03")).toBe("Dec 28, 2026 – Jan 3, 2027");
    expect(amountText(290000, "CAD")).toBe("2,900.00");
    expect(amountText(13700, "JPY")).toBe("13,700");
    expect(amountText(143930, "CAD", true)).toBe("+1,439.30");
    expect(amountText(-75505, "CAD", true)).toBe("−755.05");
    expect(receiptCode("Lisbon", "2026-11")).toBe("LIS 2026 11");
    expect(receiptCode("Él", "2026-01")).toBe("ELX 2026 01");
    expect(fileName("Apartment", "2026-11")).toBe("apartment-2026-11");
    expect(fileName("Café São Paulo!", null)).toBe("cafe-sao-paulo");
    expect(fileName("???", null)).toBe("receipt");
    expect(stamp(new Date(2026, 10, 29, 21, 41))).toEqual(["SUN 29 NOV 2026", "9:41 PM"]);
  });

  it("lists every month since the household started, newest first", () => {
    expect(receiptMonths(new Date(2026, 8, 15).getTime(), "2026-11")).toEqual(["2026-11", "2026-10", "2026-09"]);
    expect(receiptMonths(new Date(2025, 11, 1).getTime(), "2026-01")).toEqual(["2026-01", "2025-12"]);
  });

  it("prints a household's month: lines, the total, shares, Settle up and the footer, never notes", () => {
    const expenses = [
      expense("e1", "2026-11-02", "Internet", 6000, "mira", [["max", 2000], ["mira", 2000], ["jo", 2000]]),
      expense("e2", "2026-11-01", "Rent", 300000, "max", [["max", 150000], ["mira", 75000], ["jo", 75000]], { splitMode: "percent" }),
      expense("e3", "2026-11-10", "Amazon.com", 4200, "jo", [["max", 1400], ["mira", 1400], ["jo", 1400]], { originalAmount: 2999, originalCurrency: "USD", rate: "1.4004" }),
    ];
    const paid: Reimbursement[] = [{ id: "r", householdId: "h", month: "2026-11", fromUserId: "mira", toUserId: "max", amountCents: 1000, createdBy: "mira", createdAt: 0 }];
    const doc = receiptDocument({ detail: detail(), expenses, reimbursements: paid, month: "2026-11", now: new Date(2026, 10, 29, 21, 41) });
    const rows = doc.receiptSlip.rows;
    expect(rows.flatMap((row) => (row.kind === "line" ? [[row.date, row.title, row.amount, row.sub]] : []))).toEqual([
      ["NOV 01", "Rent", "3,000.00", "Max paid · by percent"],
      ["NOV 02", "Internet", "60.00", "Mira paid"],
      ["NOV 10", "Amazon.com", "42.00", "US$29.99 · jo paid"],
    ]);
    expect(rows).toContainEqual({ kind: "kv", left: "3 ITEMS", right: "CAD" });
    expect(rows).toContainEqual({ kind: "total", left: "TOTAL", right: "$3,102.00" });
    expect(rows).toContainEqual({ kind: "kv", left: "Max", right: "1,534.00", indent: true });
    expect(rows).toContainEqual({ kind: "heading", text: "SETTLE UP · NOV 30" });
    expect(rows).toContainEqual({ kind: "kv", left: "Mira pays Max", right: "714.00", indent: true });
    expect(rows).toContainEqual({ kind: "kv", left: "Max · Mira · jo", right: "CAD" });
    expect(rows).toContainEqual({ kind: "period", text: "NOVEMBER 1–30, 2026" });
    expect(texts(rows)).not.toContain("Private note");
    expect(doc.file).toBe("apartment-2026-11");
    expect(doc.title).toBe("November 2026");
    expect(doc.empty).toBe(false);
    const subtotals = doc.subtotalsSlip.rows;
    expect(subtotals).toContainEqual({ kind: "kind", text: "SUBTOTALS" });
    expect(subtotals).toContainEqual({ kind: "bar", name: "Home", amount: "3,102.00", percent: 100 });
    expect(subtotals).toContainEqual({ kind: "grid", cells: ["Max", "3,000.00", "1,534.00", "+1,466.00"] });
    expect(subtotals).toContainEqual({ kind: "small", lines: ["Subtotals in CAD, the household's currency.", "Net is paid minus share."] });
  });

  it("prints an empty month and a whole trip", () => {
    const empty = receiptDocument({ detail: detail(), expenses: [], reimbursements: [], month: "2026-06", now: new Date(2026, 10, 29) });
    expect(empty.empty).toBe(true);
    expect(empty.receiptSlip.rows).toContainEqual({ kind: "empty", title: "NO SHARED EXPENSES", detail: "in June 2026" });
    expect(empty.receiptSlip.rows).toContainEqual({ kind: "center", text: "Nothing to settle" });
    const trip = receiptDocument({
      detail: detail({ startDate: "2026-11-12", endDate: "2026-11-19" }),
      expenses: [expense("t1", "2026-10-02", "Flights", 9000, "mira", [["max", 3000], ["mira", 3000], ["jo", 3000]])],
      reimbursements: [],
      month: null,
      now: new Date(2026, 10, 29),
    });
    expect(trip.receiptSlip.rows).toContainEqual({ kind: "kind", text: "TRIP RECEIPT" });
    expect(trip.receiptSlip.rows).toContainEqual({ kind: "period", text: "NOV 12–19, 2026 · WHOLE TRIP" });
    expect(trip.receiptSlip.rows).toContainEqual({ kind: "heading", text: "SETTLE UP · WHOLE TRIP" });
    expect(trip.receiptSlip.rows).toContainEqual({ kind: "code", text: "APA 2026 11" });
    expect(trip.file).toBe("apartment");
    expect(trip.period).toBe("Whole trip · Nov 12–19, 2026");
  });
});

describe("receipt PDF", () => {
  it("writes one page per image with a valid cross-reference table", () => {
    const jpeg = new Uint8Array([0xff, 0xd8, 0xff, 0xd9]);
    const bytes = pdfDocument(
      [
        { jpeg, pixels: { width: 10, height: 20 }, points: { width: 226.77, height: 453.5 } },
        { jpeg, pixels: { width: 10, height: 30 }, points: { width: 226.77, height: 680.3 } },
      ],
      "Ap · (2)",
    );
    const text = new TextDecoder("latin1").decode(bytes);
    expect(text.startsWith("%PDF-1.4\n")).toBe(true);
    expect(text).toContain("/Type /Pages /Count 2 /Kids [4 0 R 7 0 R]");
    expect(text).toContain("/MediaBox [0 0 226.77 453.5]");
    expect(text).toContain("/Title <FEFF00410070002000B70020002800320029> /Producer (Penny)");
    // Every object starts where the cross-reference table says.
    const xref = Number(/startxref\n(\d+)/.exec(text)?.[1]);
    const entries = text.slice(xref).split("\n").slice(3, 3 + 9);
    entries.forEach((entry, index) => {
      expect(text.slice(Number(entry.slice(0, 10))).startsWith(`${String(index + 1)} 0 obj\n`)).toBe(true);
    });
    expect(text.trimEnd().endsWith("%%EOF")).toBe(true);
    expect(() => pdfDocument([], "x")).toThrow();
  });
});
