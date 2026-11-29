import { describe, expect, it } from "vitest";
import { formatCents } from "../src/design/Money";
import {
  apportion,
  assignedText,
  doneGroups,
  equalPercents,
  householdShares,
  inverseRateText,
  myHomeShare,
  nameList,
  offText,
  owesClause,
  personalNote,
  previewShares,
  sharedMoney,
  splitFooter,
  startShares,
  wentLine,
  type SharedSplit,
} from "../src/features/purchaseInbox/split";

/** Where a captured purchase goes (MAZ-291 phase 3): the Split page's shares, the footer and the Done line. Synthetic data only. */

const money = (amount: number, currency = "CAD") => formatCents(amount, currency);
const LISBON = { name: "Lisbon", currency: "EUR" };
const APARTMENT = { name: "Apartment", currency: "CAD" };
const FOUR = ["you", "jo", "mira", "sam"];
const NAMES: Record<string, string> = { you: "You", jo: "Jo", mira: "Mira", sam: "Sam" };
const name = (id: string) => NAMES[id] ?? id;
const split = (extra: Partial<SharedSplit> = {}): SharedSplit => ({ payerUserId: "you", mode: "equal", exact: {}, percent: {}, ...extra });
const RATE = { rate: "0.684369", status: "published" as const, rateDate: "2026-11-06" };

describe("shares", () => {
  it("splits equally with leftover cents to the lowest ids, in the people's order", () => {
    expect(previewShares(5418, "CAD", FOUR, split())).toEqual({
      status: "ok",
      shares: [
        { userId: "you", amount: 1354 },
        { userId: "jo", amount: 1355 },
        { userId: "mira", amount: 1355 },
        { userId: "sam", amount: 1354 },
      ],
    });
  });

  it("says what's left to assign when amounts don't add up, and adds up when they do", () => {
    const off = previewShares(5418, "CAD", FOUR, split({ mode: "exact", exact: { you: "20.00", jo: "10.00", mira: "10.00", sam: "10" } }));
    expect(off).toEqual({ status: "off", unit: "amount", assigned: 5000, left: 418 });
    expect(offText(off, 5418, (value) => money(value))).toBe("$4.18 left to assign. The shares have to add up to $54.18.");
    expect(assignedText(off, 5418, (value) => money(value))).toBe("$50.00 of $54.18");
    const over = previewShares(5418, "CAD", FOUR, split({ mode: "exact", exact: { you: "60.00" } }));
    expect(offText(over, 5418, (value) => money(value))).toBe("$5.82 too much. The shares have to add up to $54.18.");
    expect(previewShares(5418, "CAD", FOUR, split({ mode: "exact", exact: { you: "20.00", jo: "11.40", mira: "11.39", sam: "11.39" } })).status).toBe("ok");
    expect(previewShares(5418, "CAD", FOUR, split({ mode: "exact", exact: { you: "abc" } }))).toEqual({ status: "invalid" });
  });

  it("checks percentages add up to 100%", () => {
    const off = previewShares(5418, "CAD", FOUR, split({ mode: "percent", percent: { you: "40", jo: "20", mira: "20", sam: "10" } }));
    expect(off).toEqual({ status: "off", unit: "percent", assigned: 9000, left: 1000 });
    expect(offText(off, 5418, (value) => money(value))).toBe("10% left to assign. The percentages have to add up to 100%.");
    expect(assignedText(off, 5418, (value) => money(value))).toBe("90% of 100%");
    const ok = previewShares(5418, "CAD", FOUR, split({ mode: "percent", percent: { you: "40", jo: "20", mira: "20", sam: "20" } }));
    expect(ok.status === "ok" && ok.shares.map((share) => share.amount)).toEqual([2167, 1084, 1084, 1083]);
  });

  it("starts Amounts and Percent from the equal split, keeping what was typed", () => {
    expect(equalPercents(["a", "b", "c"])).toEqual({ a: "33.34", b: "33.33", c: "33.33" });
    const exact = startShares(split({ exact: { jo: "1.00" } }), "exact", 5418, FOUR, (value) => (value / 100).toFixed(2));
    expect(exact.exact).toEqual({ you: "13.54", jo: "1.00", mira: "13.55", sam: "13.54" });
    expect(startShares(split(), "percent", 5418, FOUR, String).percent).toEqual({ you: "25", jo: "25", mira: "25", sam: "25" });
  });

  it("apportions shares to another total so they add up exactly", () => {
    const shares = apportion(
      [
        { userId: "you", amount: 2000 },
        { userId: "jo", amount: 1140 },
        { userId: "mira", amount: 1139 },
        { userId: "sam", amount: 1139 },
      ],
      3708,
    );
    expect(shares.reduce((sum, share) => sum + share.amount, 0)).toBe(3708);
    expect(shares).toEqual([
      { userId: "you", amount: 1369 },
      { userId: "jo", amount: 780 },
      { userId: "mira", amount: 780 },
      { userId: "sam", amount: 779 },
    ]);
  });
});

describe("the shared expense's money (contract 2.6.0)", () => {
  it("sends the household-currency total with what was paid and the rate", () => {
    const result = sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "EUR", ids: FOUR, split: split({ mode: "exact", exact: { you: "20.00", jo: "11.40", mira: "11.39", sam: "11.39" } }), rate: RATE });
    expect(result).toMatchObject({ totalCents: 3708, splitMode: "exact", originalAmount: 5418, originalCurrency: "CAD", rate: "0.684369", rateStatus: "published", rateDate: "2026-11-06" });
    expect(result?.allocations?.reduce((sum, item) => sum + ("amountCents" in item ? item.amountCents : 0), 0)).toBe(3708);
  });

  it("sends nothing about another currency in the household's own, and percent as basis points", () => {
    const result = sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "CAD", ids: ["you", "jo"], split: split({ mode: "percent", percent: { you: "40", jo: "60" } }), rate: null });
    expect(result).toEqual({ totalCents: 5418, splitMode: "percent", allocations: [{ userId: "you", percentBasisPoints: 4000 }, { userId: "jo", percentBasisPoints: 6000 }] });
    expect(sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "CAD", ids: ["you", "jo"], split: split(), rate: null })).toEqual({ totalCents: 5418, splitMode: "equal" });
  });

  it("refuses shares that don't add up, or another currency without a rate", () => {
    expect(sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "CAD", ids: ["you", "jo"], split: split({ mode: "exact", exact: { you: "1" } }), rate: null })).toBeNull();
    expect(sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "EUR", ids: FOUR, split: split(), rate: null })).toBeNull();
  });

  it("keeps an edited rate without a rate date", () => {
    const result = sharedMoney({ amount: 5418, code: "CAD", householdCurrency: "EUR", ids: FOUR, split: split(), rate: { rate: "0.7", status: "edited" } });
    expect(result).toMatchObject({ totalCents: 3793, rateStatus: "edited" });
    expect(result).not.toHaveProperty("rateDate");
  });

  it("gives the household's shares the same split", () => {
    expect(householdShares(3708, FOUR, split({ mode: "percent", percent: { you: "40", jo: "20", mira: "20", sam: "20" } }), []).map((share) => share.amount)).toEqual([1483, 742, 742, 741]);
  });
});

describe("the footer", () => {
  it("says who owes whom in the household's currency", () => {
    const preview = previewShares(5418, "CAD", ["you", "jo"], split());
    expect(splitFooter({ household: APARTMENT, code: "CAD", amount: 5418, rate: null, ids: ["you", "jo"], meId: "you", split: split(), preview, name, money })).toBe("Jo owes you $27.09. The expense is added to Apartment for both of you.");
    expect(splitFooter({ household: APARTMENT, code: "CAD", amount: 5418, rate: null, ids: ["you", "jo"], meId: "you", split: split({ payerUserId: "jo" }), preview, name, money })).toBe("You owe Jo $27.09. The expense is added to Apartment for both of you.");
  });

  it("says what a purchase in another currency counts as in a trip's balances (cards' copy)", () => {
    const percent = split({ mode: "percent", percent: { you: "40", jo: "20", mira: "20", sam: "20" } });
    const ok = previewShares(5418, "CAD", FOUR, percent);
    expect(splitFooter({ household: LISBON, code: "CAD", amount: 5418, rate: RATE, ids: FOUR, meId: "you", split: percent, preview: ok, name, money })).toBe(
      "Recorded in CAD, as you paid. In Lisbon's balances it counts as €37.08 (1 EUR = 1.4612 CAD, Nov 6), so Jo, Mira and Sam owe you €22.25 between them.",
    );
    const amounts = split({ mode: "exact", exact: { you: "20", jo: "10", mira: "10", sam: "10" } });
    const off = previewShares(5418, "CAD", FOUR, amounts);
    expect(splitFooter({ household: LISBON, code: "CAD", amount: 5418, rate: RATE, ids: FOUR, meId: "you", split: amounts, preview: off, name, money })).toBe("Recorded in CAD. In Lisbon's balances it counts as €37.08 (1 EUR = 1.4612 CAD, Nov 6).");
    expect(splitFooter({ household: LISBON, code: "CAD", amount: 5418, rate: null, ids: FOUR, meId: "you", split: amounts, preview: off, name, money })).toBe("Recorded in CAD. Enter the rate to see what it counts as in Lisbon's balances.");
  });

  it("words the rate and the people", () => {
    expect(inverseRateText(RATE, "CAD", "EUR")).toBe("1 EUR = 1.4612 CAD, Nov 6");
    expect(nameList(["Jo"])).toBe("Jo");
    expect(nameList(["Jo", "Mira", "Sam"])).toBe("Jo, Mira and Sam");
    expect(owesClause({ payerUserId: "you", meId: "you", shares: [{ userId: "you", amount: 100 }], name, money })).toBe("nobody owes you anything");
    expect(owesClause({ payerUserId: "jo", meId: "you", shares: [{ userId: "you", amount: 0 }], name, money })).toBe("you don't owe Jo anything");
  });

  it("explains Just me's split", () => {
    expect(personalNote("equal", 3, "$54.18")).toBe("Split 3 ways with people outside Penny. Only your share counts toward your spending; the $54.18 total stays on the entry.");
    expect(personalNote("full", null, "$54.18")).toBe("All yours: the whole $54.18 counts toward your spending.");
    expect(personalNote("amount", null, "$54.18")).toBe("Only your share counts toward your spending; the $54.18 total stays on the entry.");
  });
});

describe("where it went (Done)", () => {
  const context = { home: "CAD", meId: "you", money };

  it("names the household and your share", () => {
    const expense = { title: "Metro", totalCents: 5418, splits: [{ userId: "you", amountCents: 2709 }, { userId: "jo", amountCents: 2709 }] };
    expect(wentLine({ outcome: "added", householdId: "apartment", currency: "CAD" }, { ...context, household: { ...APARTMENT }, expense })).toEqual({ icon: "people", text: "Added to Apartment", detail: "· yours $27.09", under: null, discarded: false });
  });

  it("puts a trip's own amount under the purchase's and your home share", () => {
    const expense = { title: "TAP Air Portugal", totalCents: 28237, splits: [], home: { currency: "CAD", totalCents: 41260, shareCents: 10315 } };
    expect(wentLine({ outcome: "added", householdId: "lisbon", currency: "CAD" }, { ...context, household: { ...LISBON, trip: { startDate: "2026-11-12", endDate: "2026-11-19" } }, expense })).toEqual({
      icon: "airplane",
      text: "Added to Lisbon",
      detail: "· yours $103.15",
      under: "€282.37",
      discarded: false,
    });
  });

  it("says personal, with its receipt, attached or discarded", () => {
    expect(wentLine({ outcome: "added", householdId: null, currency: "USD" }, { ...context, entry: { title: "Steam", total: 4808, share: 4808 } }).text).toBe("Added to your spending");
    expect(wentLine({ outcome: "added", householdId: null, currency: "CAD" }, { ...context, entry: { title: "Metro", total: 5418, share: 1806 } }).detail).toBe("· yours $18.06");
    expect(wentLine({ outcome: "added", householdId: null, currency: "CAD" }, { ...context, entry: { title: "Mill", total: 675, share: 675, receipt: { id: "r", name: "r.pdf", mime: "application/pdf", uri: "/api/receipts/r" } } })).toMatchObject({ icon: "link", text: "Added with its emailed receipt" });
    expect(wentLine({ outcome: "attached", householdId: null, currency: "CAD" }, { ...context, entry: { title: "Lunch", total: 675, share: 675 } }).text).toBe("Attached to Lunch");
    expect(wentLine({ outcome: "discarded", householdId: null, currency: "CAD" }, context)).toEqual({ icon: "trash", text: "Discarded", detail: null, under: null, discarded: true });
  });

  it("knows your home share without the server's home amounts only in the same currency", () => {
    const expense = { splits: [{ userId: "you", amountCents: 700 }] };
    expect(myHomeShare(expense, "CAD", "you", "CAD")).toBe(700);
    expect(myHomeShare(expense, "EUR", "you", "CAD")).toBeNull();
  });

  it("groups by the day each was handled: Today, Yesterday, Earlier", () => {
    const now = new Date(2026, 10, 9, 15).getTime();
    const at = (day: number, hour = 12) => new Date(2026, 10, day, hour).getTime();
    const items = [
      { id: "a", resolvedAt: at(9, 9), capturedAt: at(8) },
      { id: "b", resolvedAt: at(8), capturedAt: at(8) },
      { id: "c", resolvedAt: at(3), capturedAt: at(2) },
      { id: "d", resolvedAt: null, capturedAt: at(9, 8) },
    ];
    expect(doneGroups(items, now).map((group) => [group.label, group.items.map((item) => item.id)])).toEqual([
      ["Today", ["a", "d"]],
      ["Yesterday", ["b"]],
      ["Earlier", ["c"]],
    ]);
  });
});
