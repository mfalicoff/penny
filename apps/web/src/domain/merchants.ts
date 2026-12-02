// MAZ-298: merchants for Ask Penny on iOS ("Top merchants this year", "How much at Metro?"). A
// ledger has no merchant field: an expense's merchant is its title, compared with the search v1
// text normalization (docs/reference/search.md, "Text normalization"), so "Café Lou" and
// "cafe  lou" are one merchant. The web app doesn't ask questions; this is the reference the Swift
// rule (PennyDomain `Merchants`) is checked against, through contracts/fixtures/merchants.json.
//
// Amounts are the person's shares in integer cents. Only expenses count.

/** One row the rule reads: a recorded expense (personal or shared, already your share). */
export type MerchantEntry = { id: string; title: string; kind: string; share: number; date: string };

export type MerchantTotal = {
  /** The normalized title every row of this merchant has. */
  key: string;
  /** The title of the merchant's newest row (the smallest id on the same day). */
  name: string;
  amountCents: number;
  count: number;
};

/** The search v1 normalization: NFKD, no nonspacing marks, lowercase, final sigma and ß folded,
 * each whitespace run one space, the ends trimmed. */
export function merchantKey(title: string): string {
  return title
    .normalize("NFKD")
    .replace(/\p{Mn}/gu, "")
    .toLowerCase()
    .replace(/ς/g, "σ")
    .replace(/ß/g, "ss")
    .replace(/\p{White_Space}+/gu, " ")
    .replace(/^ | $/g, "");
}

/** Whether `title` is at `merchant`: its key holds the merchant's key as whole words ("Metro"
 * matches "Metro Plus" and "The metro", not "Metronome"). An empty merchant matches nothing. */
export function matchesMerchant(title: string, merchant: string): boolean {
  const needle = merchantKey(merchant);
  if (needle === "") return false;
  return ` ${merchantKey(title)} `.includes(` ${needle} `);
}

/** Expenses dated from `from` to `to` (inclusive, `YYYY-MM-DD`; omitted: unbounded) grouped by
 * merchant: the largest amount first, then the most expenses, then the key in code-unit order.
 * Rows with an empty title, and rows that aren't expenses, are left out. */
export function merchantTotals(entries: MerchantEntry[], range: { from?: string; to?: string } = {}): MerchantTotal[] {
  const groups = new Map<string, MerchantTotal & { newest: { date: string; id: string } }>();
  for (const entry of entries) {
    if (entry.kind !== "expense") continue;
    if (range.from !== undefined && entry.date < range.from) continue;
    if (range.to !== undefined && entry.date > range.to) continue;
    const key = merchantKey(entry.title);
    if (key === "") continue;
    const group = groups.get(key);
    if (group === undefined) {
      groups.set(key, { key, name: entry.title, amountCents: entry.share, count: 1, newest: { date: entry.date, id: entry.id } });
      continue;
    }
    group.amountCents += entry.share;
    group.count += 1;
    if (entry.date > group.newest.date || (entry.date === group.newest.date && entry.id < group.newest.id)) {
      group.newest = { date: entry.date, id: entry.id };
      group.name = entry.title;
    }
  }
  return [...groups.values()]
    .map(({ key, name, amountCents, count }) => ({ key, name, amountCents, count }))
    .sort((a, b) => b.amountCents - a.amountCents || b.count - a.count || (a.key < b.key ? -1 : a.key > b.key ? 1 : 0));
}
