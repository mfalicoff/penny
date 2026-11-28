// @vitest-environment node
import { describe, expect, it } from "vitest";
import { currencies, homeCurrencies } from "@domain/currency.ts";
import { currencySchema } from "../src/api/ledger";
import { searchResponseSchema } from "../src/api/schemas";
import { formatCents, formatWhole, minorScale } from "../src/design/Money";
import { dayTotal } from "../src/features/activity/data";
import { amountPlaceholder } from "../src/features/entries/EntryParts";
import { homeAmountsOf } from "../src/features/households/sharedCurrency";

// MAZ-151 phase 3 (contract 2.7.0): any listed currency is a home currency, with home amounts in
// its minor units, and shared search results carry the viewer's home amounts. Synthetic data only.

describe("home currencies", () => {
  it("are every listed currency", () => {
    expect(homeCurrencies).toEqual(currencies.map((info) => info.code));
    for (const code of ["JPY", "KWD", "CHF", "CAD"]) expect(currencySchema.safeParse(code).success).toBe(true);
    for (const code of ["XXX", "jpy", ""]) expect(currencySchema.safeParse(code).success).toBe(false);
  });

  it("format and type home amounts with the currency's decimals, not cents", () => {
    expect(formatCents(1240, "JPY")).toBe("JP¥1,240");
    expect(formatCents(-28152, "KWD", { signed: true })).toMatch(/^−.*28\.152$/);
    expect(formatWhole(28152, "KWD")).toMatch(/28$/);
    expect([minorScale("JPY"), minorScale("CAD"), minorScale("KWD")]).toEqual([1, 100, 1000]);
    expect([amountPlaceholder("JPY"), amountPlaceholder("CAD"), amountPlaceholder("KWD")]).toEqual(["0", "0.00", "0.000"]);
  });
});

const sharedItem = (home: Record<string, unknown> | undefined) => ({
  key: "shared:museum",
  source: "shared",
  match: null,
  entry: {
    id: "museum", householdId: "lisbon", householdName: "Lisbon", householdCurrency: "EUR", title: "Museum", date: "2026-11-10",
    totalCents: 6824, shareCents: 3412, payerUserId: "bea", payer: { email: "bea@example.test" }, paidByYou: false,
    category: { name: "Fun", icon: "musical-notes-outline", color: "#C77DBA" }, note: "",
    originalAmount: 10000, originalCurrency: "CAD", rate: "0.682361", rateStatus: "provisional", rateDate: "2026-11-09",
    ...(home ? { home } : {}),
  },
});

describe("shared search results (contract 2.7.0)", () => {
  it("keep the viewer's home amounts and count them like projection rows", () => {
    const page = searchResponseSchema.parse({
      version: 1,
      items: [sharedItem({ currency: "USD", totalCents: 7387, shareCents: 3694, rate: "0.738656", rateStatus: "provisional", rateDate: "2026-11-09" })],
      totalCount: 1,
      nextCursor: null,
    });
    const item = page.items[0];
    if (item?.source !== "shared") throw new Error("expected a shared result");
    expect(item.entry.home).toMatchObject({ currency: "USD", totalCents: 7387, shareCents: 3694 });
    // Paid in CAD, seen in USD: the row leads with the home share and keeps what was paid.
    expect(homeAmountsOf(item.entry, "USD")).toMatchObject({ total: 7387, share: 3694, originalAmount: 10000, originalCurrency: "CAD", rate: "0.738656" });
    expect(dayTotal([{ key: item.key, source: "shared", date: item.entry.date, entry: item.entry }], "USD", "2026-11-10")).toEqual({ cents: -3694, currency: "USD" });
  });

  it("from servers before 2.7.0 stay in the household's currency", () => {
    const page = searchResponseSchema.parse({ version: 1, items: [sharedItem(undefined)], totalCount: 1, nextCursor: null });
    const item = page.items[0];
    if (item?.source !== "shared") throw new Error("expected a shared result");
    expect(homeAmountsOf(item.entry, "USD")).toBeNull();
    expect(dayTotal([{ key: item.key, source: "shared", date: item.entry.date, entry: item.entry }], "USD", "2026-11-10")).toEqual({ cents: -3412, currency: "EUR" });
  });
});
