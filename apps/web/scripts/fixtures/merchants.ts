// MAZ-298: merchants for Ask Penny (`merchantTotals`, `matchesMerchant`). Kept beside
// generate-golden.ts, which writes it as contracts/fixtures/merchants.json. Inputs are curated here
// (made-up merchants); each expectation is computed by the reference rule.
import { matchesMerchant, merchantTotals, type MerchantEntry } from "../../src/domain/merchants.ts";

export function merchants(generator: string) {
  const entry = (id: string, title: string, share: number, date: string, kind = "expense"): MerchantEntry => ({ id, title, kind, share, date });
  const entries: MerchantEntry[] = [
    entry("e01", "Metro", 4890, "2026-11-09"),
    entry("e02", "metro", 3125, "2026-11-02"),
    entry("e03", "  METRO  ", 2210, "2026-10-28"),
    entry("e04", "Café Lou", 640, "2026-11-08"),
    entry("e05", "Cafe  Lou", 1280, "2026-11-08"),
    entry("e06", "Rent", 145000, "2026-11-01"),
    entry("e07", "Train to Montréal", 5400, "2026-10-03"),
    entry("e08", "Metro Plus", 1999, "2026-11-05"),
    entry("e09", "Metronome lessons", 6000, "2026-11-04"),
    entry("e10", "Payday", 320000, "2026-11-01", "income"),
    entry("e11", "TFSA", 20000, "2026-11-06", "investment"),
    entry("e12", "   ", 900, "2026-11-03"),
    entry("e13", "Straße Bäckerei", 1150, "2026-11-07"),
    entry("e14", "strasse backerei", 1150, "2026-09-30"),
    entry("e15", "Dinner at Chez Lou", 7200, "2026-10-04"),
    entry("e16", "Zoo", 1999, "2026-11-05"),
  ];
  const ranges: { name: string; from?: string; to?: string }[] = [
    { name: "all time" },
    { name: "November", from: "2026-11-01", to: "2026-11-30" },
    { name: "October", from: "2026-10-01", to: "2026-10-31" },
    { name: "from November 5", from: "2026-11-05" },
    { name: "until September 30", to: "2026-09-30" },
    { name: "an empty month", from: "2026-12-01", to: "2026-12-31" },
  ];
  const totals = ranges.map(({ name, from, to }) => ({
    name, ...(from === undefined ? {} : { from }), ...(to === undefined ? {} : { to }),
    expected: merchantTotals(entries, { ...(from === undefined ? {} : { from }), ...(to === undefined ? {} : { to }) }),
  }));
  const pairs: [string, string][] = [
    ["Metro", "metro"], ["Metro Plus", "Metro"], ["The metro", "METRO"], ["Metronome lessons", "Metro"],
    ["Café Lou", "cafe lou"], ["Dinner at Chez Lou", "Lou"], ["Dinner at Chez Lou", "chez"], ["Rent", ""],
    ["Rent", "   "], ["Straße Bäckerei", "strasse"], ["Train to Montréal", "montreal"], ["Train to Montréal", "mont"],
    ["", "Metro"], ["Metro-Plus", "Metro"],
  ];
  const matches = pairs.map(([title, merchant]) => ({ title, merchant, matches: matchesMerchant(title, merchant) }));
  return {
    generator,
    description: "Merchants for Ask Penny on iOS (MAZ-298): an expense's merchant is its title under the search v1 normalization. `totals` groups `entries` by merchant for a date range (inclusive; absent bounds are open); `matches` says whether a title is at a merchant (its normalized words contain the merchant's).",
    entries,
    totals,
    matches,
  };
}
