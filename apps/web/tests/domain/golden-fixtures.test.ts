// @vitest-environment node
// MAZ-62 shared golden fixtures, consumed through strict typed models: an unknown,
// missing or mistyped field fails here just as it does in the C# and Swift suites.
import { test } from "vitest";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import { z } from "zod";
import { cents, materialize, nextOccurrence, personalShare, type Ledger } from "../../src/domain/ledger.ts";
import { mergeLedger } from "../../src/domain/merge.ts";
import { recurringSuggestions, suggestionKey } from "../../src/domain/suggestions.ts";
import { calculateHouseholdSplits, memberAmounts, settleIn, sharedExpenseCurrencyProblem } from "../../src/domain/households.ts";
import { ledgerWriteSchema } from "../../src/validation/ledger.ts";
import {
  convertAmount, crossRate, currencies, entryAmounts, homeCurrencies, normalizeRate, parseAmount, publishedRateDate, reconvertEntry,
} from "../../src/domain/currency.ts";
import { selectTransactions } from "../../src/domain/selectors/transactions.ts";
import { dateKeyIn } from "../../src/domain/calendar.ts";
import { isExpected, monthBreakdown, summarizeMonth } from "../../src/domain/summary.ts";
import { ledgerWithHouseholds, sharedCategoryId, type ProjectedExpense } from "../../src/domain/householdProjection.ts";
import { selectOverview } from "../../src/domain/selectors/overview.ts";
import { monthReview, reviewBannerMonth } from "../../src/domain/monthReview.ts";
import { generated, manifest, sha256 } from "../../scripts/fixtures/generate-golden.ts";
import { applyPendingEdits } from "../../../../scripts/test-env/seed.mjs";

const root = new URL("../../../../", import.meta.url);
const text = (name: string) => readFileSync(new URL(`contracts/fixtures/${name}`, root), "utf8");
const parse = <T>(schema: z.ZodType<T>, name: string): T => schema.parse(JSON.parse(text(name)));

const date = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);
const frequency = z.enum(["weekly", "monthly", "yearly"]);
const shareMode = z.enum(["full", "equal", "amount", "percent"]);
const entryKind = z.enum(["expense", "income", "investment"]);

const Money = z.strictObject({
  generator: z.string(),
  description: z.string(),
  parse: z.array(z.union([
    z.strictObject({ input: z.string(), cents: z.number().int().nonnegative() }),
    z.strictObject({ input: z.string(), error: z.string().min(1) }),
  ])).min(10),
  personalShares: z.array(z.union([
    z.strictObject({ total: z.number().int().positive(), mode: shareMode, input: z.string(), share: z.number().int().nonnegative() }),
    z.strictObject({ total: z.number().int().positive(), mode: shareMode, input: z.string(), error: z.string().min(1) }),
  ])).min(10),
  ledgerAmounts: z.array(z.strictObject({ total: z.number(), share: z.number(), valid: z.boolean() })).min(5),
  ledgerParticipants: z.array(z.strictObject({ kind: entryKind, list: z.enum(["transaction", "recurring"]), participants: z.number().nullable(), valid: z.boolean() })).min(10),
});

const Outcome = <T extends z.ZodRawShape, V extends z.ZodRawShape>(input: T, value: V) =>
  z.union([z.strictObject({ ...input, ...value }), z.strictObject({ ...input, error: z.string().min(1) })]);
const rateText = z.string().regex(/^\d+(\.\d+)?$/);
const rateStatus = z.enum(["published", "provisional", "edited"]);
const Currency = z.strictObject({
  generator: z.string(),
  description: z.string(),
  currencies: z.array(z.strictObject({ code: z.string().regex(/^[A-Z]{3}$/), name: z.string().min(1), minorUnits: z.union([z.literal(0), z.literal(2), z.literal(3)]) })).min(150),
  homeCurrencies: z.array(z.string()).min(1),
  parse: z.array(Outcome({ input: z.string(), currency: z.string() }, { amount: z.number().int().nonnegative() })).min(10),
  rates: z.array(Outcome({ input: z.string() }, { rate: rateText })).min(10),
  conversions: z.array(z.strictObject({ amount: z.number().int().nonnegative(), from: z.string(), rate: rateText, home: z.string(), converted: z.number().int().nonnegative() })).min(10),
  crossRates: z.array(z.strictObject({ fromPerBase: rateText, toPerBase: rateText, rate: rateText.nullable() })).min(5),
  rateDates: z.array(z.strictObject({ published: z.array(date), date, expected: z.strictObject({ date, provisional: z.boolean() }).nullable() })).min(5),
  entryAmounts: z.array(Outcome(
    { amount: z.string(), currency: z.string(), home: z.string(), rate: rateText.optional(), mode: shareMode, split: z.string() },
    { expected: z.strictObject({ originalAmount: z.number().int(), total: z.number().int(), share: z.number().int() }) },
  )).min(10),
  reconversions: z.array(z.strictObject({
    home: z.string(),
    entry: z.record(z.string(), z.unknown()),
    next: z.strictObject({ rate: rateText, rateStatus, rateDate: date.optional() }),
    expected: z.record(z.string(), z.unknown()),
  })).min(5),
  ledgers: z.array(z.strictObject({ name: z.string(), ledger: z.record(z.string(), z.unknown()), valid: z.boolean() })).min(15),
  recurringRules: z.array(z.strictObject({ name: z.string(), today: date, ledger: z.record(z.string(), z.unknown()), expected: z.record(z.string(), z.unknown()) })).min(5),
});

const Recurrence = z.strictObject({
  generator: z.string(),
  description: z.string(),
  next: z.array(z.strictObject({ date, frequency, anchorDay: z.number().int().min(1).max(31), next: date })).min(10),
  sequences: z.array(z.strictObject({ start: date, frequency, anchorDay: z.number().int().min(1).max(31), dates: z.array(date).length(13) })).min(3),
});

const LedgerShape = z.custom<Ledger>((value) => ledgerWriteSchema.safeParse({ revision: 0, ledger: value }).success, "a valid v4 ledger");
const Merge = z.strictObject({
  generator: z.string(),
  description: z.string(),
  cases: z.array(z.strictObject({ name: z.string(), base: LedgerShape, local: LedgerShape, remote: LedgerShape, expected: LedgerShape })).min(5),
});

const KindTotals = z.strictObject({ income: z.number().int(), expense: z.number().int(), investment: z.number().int() });
const MonthTotals = z.strictObject({
  generator: z.string(),
  description: z.string(),
  todayCases: z.array(z.strictObject({ instant: z.iso.datetime(), timeZone: z.string().min(1), today: date })).min(5),
  ledgers: z.record(z.string(), LedgerShape),
  cases: z.array(z.strictObject({
    name: z.string(),
    ledger: z.string(),
    today: date,
    clock: z.strictObject({ instant: z.iso.datetime(), timeZone: z.string().min(1) }).optional(),
    month: z.string().regex(/^\d{4}-\d{2}$/),
    expected: z.strictObject({
      recorded: KindTotals, projected: KindTotals, expectedIncome: z.number().int(),
      recordedNet: z.number().int(), projectedNet: z.number().int(),
      expectedIds: z.array(z.string()), scheduledIds: z.array(z.string()),
    }),
  })).min(5),
});

const SharedCategory = z.strictObject({ name: z.string(), icon: z.string(), color: z.string() });
const Payer = z.strictObject({ email: z.string(), displayName: z.string().optional(), deleted: z.literal(true).optional() });
const ReviewProjection = z.strictObject({
  id: z.string(), householdId: z.string(), householdName: z.string(), householdCurrency: z.string(), title: z.string(), date,
  totalCents: z.number().int().positive(), shareCents: z.number().int().nonnegative(), category: SharedCategory, note: z.string(),
  payerUserId: z.string(), payer: Payer, paidByYou: z.boolean(), scheduled: z.boolean().optional(), recurringId: z.string().optional(),
});
const Compared = z.strictObject({ month: z.string(), spent: z.number().int().nullable(), change: z.number().int().nullable() });
const Review = z.strictObject({
  month: z.string(), empty: z.boolean(), spent: z.number().int(), cameIn: z.number().int(), invested: z.number().int(), leftOver: z.number().int(),
  previous: Compared, lastYear: Compared,
  biggestChanges: z.array(z.strictObject({
    key: z.string(), name: z.string(), icon: z.string(), color: z.string(), current: z.number().int(), previous: z.number().int(), change: z.number().int(), percent: z.number().int().nullable(),
  })).max(3),
  shared: z.strictObject({
    count: z.number().int(), spent: z.number().int(),
    top: z.strictObject({ id: z.string(), title: z.string(), categoryId: z.string(), date, share: z.number().int(), total: z.number().int(), paidByYou: z.boolean().nullable(), payer: Payer.nullable() }).nullable(),
  }),
  split: z.strictObject({ count: z.number().int(), total: z.number().int(), share: z.number().int(), othersPaid: z.number().int() }),
  daysWithoutSpending: z.number().int().nonnegative(),
  longestRun: z.strictObject({ start: date, end: date, days: z.number().int().positive() }).nullable(),
});
const MonthReviews = z.strictObject({
  generator: z.string(),
  description: z.string(),
  ledgers: z.record(z.string(), LedgerShape),
  projections: z.record(z.string(), z.array(ReviewProjection)),
  cases: z.array(z.strictObject({ name: z.string(), ledger: z.string(), projection: z.string(), month: z.string(), today: date, expected: Review })).min(8),
  banner: z.array(z.strictObject({ today: date, month: z.string().nullable() })).min(4),
});
const SharedCategories = z.strictObject({
  generator: z.string(),
  description: z.string(),
  month: z.string().regex(/^\d{4}-\d{2}$/),
  ledger: LedgerShape,
  projection: z.array(z.strictObject({
    id: z.string().min(1), householdId: z.string().min(1), date, totalCents: z.number().int().positive(),
    shareCents: z.number().int().nonnegative(), category: SharedCategory,
  })).min(5),
  expected: z.strictObject({
    categoryIds: z.record(z.string(), z.string().min(1)),
    addedCategories: z.array(z.strictObject({ id: z.string().min(1), kind: z.literal("expense"), name: z.string(), icon: z.string(), color: z.string() })),
    spending: z.record(z.string(), z.number().int().positive()),
  }),
});

const Manifest = z.strictObject({
  version: z.literal(1),
  description: z.string(),
  fixtures: z.array(z.strictObject({
    file: z.string().regex(/^[a-z-]+\.json$/),
    sha256: z.string().regex(/^[0-9a-f]{64}$/),
    generatedBy: z.string().nullable(),
    consumers: z.strictObject({
      typescript: z.array(z.string()).min(1),
      csharp: z.union([z.array(z.string()).min(1), z.string().min(1)]),
      swift: z.union([z.array(z.string()).min(1), z.string().min(1)]),
    }),
  })),
});

const reference = z.string().regex(/^\$(user|household|expense):[a-z0-9-]+$/);
// "$today" dates (real-time scenarios) are checked as a concrete day.
const SeedLedger = z.custom<Ledger>((value) => value !== undefined && ledgerWriteSchema.safeParse({ revision: 0, ledger: value }).success, "a valid v4 ledger");
const Step = z.union([
  z.strictObject({ clock: z.iso.datetime() }),
  z.strictObject({ as: z.string(), ledger: SeedLedger }),
  z.strictObject({ as: z.string(), rename: z.partialRecord(z.enum(["categories", "accounts", "trips"]), z.record(z.string(), z.string().min(1))) }),
  z.strictObject({ as: z.string(), linkTrip: z.strictObject({ trip: z.string(), household: z.string() }) }),
  z.strictObject({ as: z.string(), createHousehold: z.strictObject({ ref: z.string(), name: z.string(), currency: z.string(), timezoneOffsetMinutes: z.number().int() }) }),
  z.strictObject({ as: z.string(), createTrip: z.strictObject({ ref: z.string(), name: z.string(), currency: z.string(), startDate: date, endDate: date, timezoneOffsetMinutes: z.number().int() }) }),
  z.strictObject({ as: z.string(), invite: z.strictObject({ household: z.string(), ref: z.string() }) }),
  z.strictObject({ as: z.string(), join: z.strictObject({ invite: z.string(), timezoneOffsetMinutes: z.number().int() }) }),
  z.strictObject({ as: z.string(), expense: z.strictObject({ household: z.string(), ref: z.string(), body: z.record(z.string(), z.unknown()) }) }),
  z.strictObject({ as: z.string(), sharedRecurring: z.strictObject({ household: z.string(), ref: z.string(), body: z.record(z.string(), z.unknown()) }) }),
  z.strictObject({ as: z.string(), reimburse: z.strictObject({ household: z.string(), month: z.string().regex(/^\d{4}-\d{2}$/), fromUserId: reference, toUserId: reference, amountCents: z.number().int().positive() }) }),
  z.strictObject({ as: z.string(), leave: z.strictObject({ household: z.string() }) }),
]);
const SearchExpectation = z.strictObject({
  as: z.string(),
  request: z.strictObject({ query: z.string() }),
  keys: z.array(z.string().regex(/^(personal:[a-z0-9-]+|shared:\$expense:[a-z0-9-]+)$/)),
  matches: z.array(z.enum(["title", "text", "typo", "meaning"]).nullable()),
  meaningAllowedAfter: z.boolean(),
  excludes: z.array(z.string()),
  why: z.string().min(1),
});
const Seeds = z.strictObject({
  version: z.literal(1),
  description: z.string(),
  scenarios: z.array(z.strictObject({
    name: z.string().regex(/^[a-z-]+$/),
    summary: z.string(),
    clock: z.iso.datetime(),
    users: z.array(z.string().regex(/^[a-z]+$/)).min(1),
    displayNames: z.record(z.string().regex(/^[a-z]+$/), z.string().min(1).max(60)).optional(),
    steps: z.array(Step),
    searchExpectations: z.array(SearchExpectation).optional(),
    pendingEdits: z.strictObject({
      as: z.string(),
      description: z.string(),
      create: z.array(z.record(z.string(), z.unknown())),
      edit: z.array(z.strictObject({ id: z.string(), patch: z.record(z.string(), z.unknown()) })),
      delete: z.array(z.string()),
      localSearch: z.array(z.strictObject({ query: z.string(), expectedIds: z.array(z.string()) })),
    }).optional(),
  })).min(2),
});

const Totals = z.strictObject({ expenseCents: z.number().int(), incomeCents: z.number().int(), investmentCents: z.number().int() });
const Redesign = z.strictObject({
  version: z.literal(2),
  description: z.string(),
  clock: z.iso.datetime(),
  palettes: z.array(z.enum(["light", "dark"])).length(2),
  totals: z.record(z.string(), z.strictObject({
    description: z.string(),
    // The person's clock and time zone decide today (MAZ-136); `today` is their local date.
    clock: z.iso.datetime(),
    timeZone: z.string().min(1),
    today: date,
    recorded: Totals,
    // Ledger income dated after today: in Projected, not in recorded totals.
    expected: z.array(z.strictObject({ title: z.string(), date, shareCents: z.number().int() })),
    scheduled: z.array(z.strictObject({ source: z.enum(["personal", "shared"]), title: z.string(), date, shareCents: z.number().int() })),
    projected: Totals,
  })),
  states: z.array(z.strictObject({
    specimen: z.string(),
    platform: z.string(),
    appearances: z.array(z.enum(["light", "dark"])).min(1),
    scenario: z.string().nullable(),
    as: z.string().optional(),
    client: z.enum(["signed-out", "static"]).optional(),
    oidc: z.boolean().optional(),
    view: z.string().min(1),
    totals: z.string().optional(),
    month: z.string().optional(),
    search: z.strictObject({ query: z.string() }).optional(),
    blockedBy: z.string().optional(),
    fault: z.record(z.string(), z.unknown()).optional(),
    expect: z.strictObject({ status: z.number().int(), retryStatus: z.number().int() }).optional(),
    staleWrite: z.strictObject({
      method: z.string(),
      path: z.string(),
      requests: z.array(z.strictObject({ body: z.record(z.string(), z.unknown()), expectStatus: z.number().int(), expectError: z.string().optional() })).min(2),
    }).optional(),
  })),
});

test("currency fixtures match the currency list, conversion, cross rates and the ledger write rules (MAZ-151)", () => {
  const golden = parse(Currency, "currency.json");
  assert.deepEqual(golden.currencies, currencies.map(({ code, name, minorUnits }) => ({ code, name, minorUnits })));
  assert.deepEqual(golden.homeCurrencies, [...homeCurrencies]);
  for (const item of golden.parse)
    if ("error" in item) assert.throws(() => parseAmount(item.input, item.currency), { message: item.error }, item.input);
    else assert.equal(parseAmount(item.input, item.currency), item.amount, item.input);
  for (const item of golden.rates)
    if ("error" in item) assert.throws(() => normalizeRate(item.input), { message: item.error }, item.input);
    else assert.equal(normalizeRate(item.input), item.rate, item.input);
  for (const item of golden.conversions) assert.equal(convertAmount(item.amount, item.from, item.rate, item.home), item.converted, JSON.stringify(item));
  for (const item of golden.crossRates) assert.equal(crossRate(item.fromPerBase, item.toPerBase), item.rate, JSON.stringify(item));
  for (const item of golden.rateDates) assert.deepEqual(publishedRateDate(item.published, item.date), item.expected, JSON.stringify(item));
  for (const item of golden.entryAmounts) {
    const run = () => entryAmounts({ amount: item.amount, currency: item.currency, home: item.home, rate: item.rate, mode: item.mode, split: item.split });
    if ("error" in item) assert.throws(run, { message: item.error }, JSON.stringify(item));
    else assert.deepEqual(run(), item.expected, JSON.stringify(item));
  }
  for (const item of golden.reconversions)
    assert.deepEqual(JSON.parse(JSON.stringify(reconvertEntry(item.entry as never, item.home, item.next))), item.expected, JSON.stringify(item));
  for (const item of golden.ledgers)
    assert.equal(ledgerWriteSchema.safeParse({ revision: 0, ledger: item.ledger }).success, item.valid, item.name);
  // Contract 2.8.0: each recorded entry is valid in the ledger it lands in, and the result is what materialize gives.
  for (const item of golden.recurringRules) {
    assert.deepEqual(JSON.parse(JSON.stringify(materialize(item.ledger as never, item.today))), item.expected, item.name);
    assert.ok(ledgerWriteSchema.safeParse({ revision: 0, ledger: item.expected }).success, item.name);
  }
});

const SharedCurrency = z.strictObject({
  generator: z.string(),
  description: z.string(),
  memberAmounts: z.array(z.strictObject({
    name: z.string(), expense: z.strictObject({ totalCents: z.number().int(), originalAmount: z.number().int().optional(), originalCurrency: z.string().optional() }),
    shareCents: z.number().int(), householdCurrency: z.string(), home: z.string(), rate: rateText.nullable(),
    expected: z.strictObject({ totalCents: z.number().int(), shareCents: z.number().int() }).nullable().optional(), error: z.string().optional(),
  })).min(8),
  settleIn: z.array(z.strictObject({
    name: z.string(), balances: z.array(z.strictObject({ userId: z.string(), balanceCents: z.number().int() })), from: z.string(), to: z.string(), rate: rateText,
    expected: z.strictObject({
      balances: z.array(z.strictObject({ userId: z.string(), balanceCents: z.number().int() })),
      suggestions: z.array(z.strictObject({ fromUserId: z.string(), toUserId: z.string(), amountCents: z.number().int().positive() })),
    }).optional(),
    error: z.string().optional(),
  })).min(4),
  expenses: z.array(z.strictObject({ name: z.string(), householdCurrency: z.string(), expense: z.record(z.string(), z.unknown()), problem: z.string().nullable() })).min(5),
  projection: z.strictObject({ ledger: z.record(z.string(), z.unknown()), rows: z.array(z.record(z.string(), z.unknown())).min(3), expected: z.array(z.record(z.string(), z.unknown())).min(3) }),
});

test("shared currency fixtures match member amounts, settle-up and the personal view (MAZ-151 phase 2)", () => {
  const golden = parse(SharedCurrency, "shared-currency.json");
  for (const item of golden.memberAmounts) {
    const run = () => memberAmounts(item.expense, item.shareCents, item.householdCurrency, item.home, item.rate);
    if (item.error !== undefined) assert.throws(run, { message: item.error }, item.name);
    else assert.deepEqual(run(), item.expected, item.name);
  }
  for (const item of golden.settleIn) {
    const run = () => settleIn(item.balances, item.from, item.to, item.rate);
    if (item.error !== undefined) assert.throws(run, { message: item.error }, item.name);
    else assert.deepEqual(run(), item.expected, item.name);
  }
  for (const item of golden.expenses)
    assert.equal(sharedExpenseCurrencyProblem(item.expense as { totalCents: number }, item.householdCurrency), item.problem, item.name);
  const view = ledgerWithHouseholds(golden.projection.ledger as Ledger, golden.projection.rows as ProjectedExpense[]);
  const keys = ["id", "total", "share", "originalAmount", "originalCurrency", "rate", "rateStatus", "rateDate"];
  assert.deepEqual(view.transactions.map((entry) => Object.fromEntries(Object.entries(entry).filter(([key]) => keys.includes(key)))), golden.projection.expected);
});

test("money fixtures match the amount parser, personal shares and ledger bounds", () => {
  const golden = parse(Money, "money.json");
  for (const item of golden.parse)
    if ("error" in item) assert.throws(() => cents(item.input), { message: item.error }, item.input);
    else assert.equal(cents(item.input), item.cents, item.input);
  for (const item of golden.personalShares)
    if ("error" in item) assert.throws(() => personalShare(item.total, item.mode, item.input), { message: item.error });
    else assert.equal(personalShare(item.total, item.mode, item.input), item.share);
  const ledger = (total: number, share: number) => ({
    version: 4, currency: "CAD", accounts: [], trips: [], recurring: [],
    categories: [{ id: "food", name: "Food", icon: "cafe-outline", color: "#E47850", kind: "expense" }],
    transactions: [{ id: "t", title: "Sample", kind: "expense", total, share, categoryId: "food", date: "2026-10-01", note: "" }],
  });
  for (const item of golden.ledgerAmounts)
    assert.equal(ledgerWriteSchema.safeParse({ revision: 0, ledger: ledger(item.total, item.share) }).success, item.valid, JSON.stringify(item));
  // Contract 2.2.0: the optional participant count, built as the C# and Swift golden tests build it.
  for (const item of golden.ledgerParticipants) {
    const entry = {
      id: "t", title: "Sample", kind: item.kind, total: 1000, share: item.kind === "expense" ? 500 : 1000,
      ...(item.participants === null ? {} : { participants: item.participants }), categoryId: "c", date: "2026-10-01", note: "",
    };
    const written = {
      version: 4, currency: "CAD", accounts: [], trips: [],
      categories: [{ id: "c", name: "Category", icon: "cafe-outline", color: "#E47850", kind: item.kind }],
      transactions: item.list === "transaction" ? [entry] : [],
      recurring: item.list === "recurring" ? [{ ...entry, frequency: "monthly", nextDate: "2026-11-01", anchorDay: 1, active: true }] : [],
    };
    assert.equal(ledgerWriteSchema.safeParse({ revision: 0, ledger: written }).success, item.valid, JSON.stringify(item));
  }
});

test("recurrence fixtures match next occurrence and keep the anchor", () => {
  const golden = parse(Recurrence, "recurrence.json");
  for (const item of golden.next) assert.equal(nextOccurrence(item.date, item.frequency, item.anchorDay), item.next, JSON.stringify(item));
  for (const item of golden.sequences)
    for (let index = 1; index < item.dates.length; index++)
      assert.equal(nextOccurrence(item.dates[index - 1], item.frequency, item.anchorDay), item.dates[index]);
});

const Suggestion = z.strictObject({
  id: z.string(), kind: entryKind, key: z.string().min(1), frequency, title: z.string().min(1),
  total: z.number().int().positive(), share: z.number().int().nonnegative(), participants: z.number().int().min(2).max(100).optional(),
  categoryId: z.string(), accountId: z.string().optional(), previousShare: z.number().int().nonnegative().optional(),
  originalAmount: z.number().int().positive().optional(), originalCurrency: z.string().optional(), rate: z.string().optional(),
  anchorDay: z.number().int().min(1).max(31), nextDate: date, count: z.number().int().min(2),
  firstDate: date, lastDate: date, entryIds: z.array(z.string()).min(2),
});
const RecurringSuggestionsFixture = z.strictObject({
  generator: z.string(),
  description: z.string(),
  keys: z.array(z.strictObject({ title: z.string(), key: z.string() })).min(5),
  cases: z.array(z.strictObject({ name: z.string(), today: date, ledger: LedgerShape, expected: z.array(Suggestion) })).min(10),
});

test("recurring-suggestion fixtures match the title keys and the suggestions (MAZ-290)", () => {
  const golden = parse(RecurringSuggestionsFixture, "recurring-suggestions.json");
  for (const item of golden.keys) assert.equal(suggestionKey(item.title), item.key, item.title);
  for (const item of golden.cases)
    assert.deepEqual(JSON.parse(JSON.stringify(recurringSuggestions(item.ledger, item.today))), item.expected, item.name);
  // Every case named in the issue is covered: a suggestion and a case with none.
  assert.ok(golden.cases.some((item) => item.expected.length === 0));
  assert.ok(golden.cases.some((item) => item.expected.some((s) => s.kind === "income")));
  assert.ok(golden.cases.some((item) => item.expected.some((s) => s.kind === "investment")));
  assert.ok(golden.cases.some((item) => item.expected.some((s) => s.previousShare !== undefined)));
});

test("merge-conflict fixtures match the offline three-way merge", () => {
  for (const item of parse(Merge, "merge-conflicts.json").cases)
    assert.deepEqual(JSON.parse(JSON.stringify(mergeLedger(item.base, item.local, item.remote))), item.expected, item.name);
});

test("month-totals fixtures: income dated after today is expected, at the boundary and across time zones", () => {
  const golden = parse(MonthTotals, "month-totals.json");
  for (const item of golden.todayCases) assert.equal(dateKeyIn(new Date(item.instant), item.timeZone), item.today, JSON.stringify(item));
  for (const item of golden.cases) {
    const ledger = golden.ledgers[item.ledger]!;
    if (item.clock) assert.equal(dateKeyIn(new Date(item.clock.instant), item.clock.timeZone), item.today, item.name);
    const summary = summarizeMonth(ledger, item.month, { today: item.today });
    const { recorded, projected, expectedIncome, recordedNet, projectedNet } = item.expected;
    assert.deepEqual(summary, { recorded, projected, expectedIncome, recordedNet, projectedNet }, item.name);
    const overview = selectOverview(ledger, { month: item.month, day: null, filter: "all", categoryId: null, search: "", today: item.today });
    assert.deepEqual(overview.expected.map((entry) => entry.id).sort(), item.expected.expectedIds, item.name);
    assert.deepEqual(overview.scheduled.map((entry) => entry.id).sort(), item.expected.scheduledIds, item.name);
    assert.deepEqual(overview.summary, summary.projected, item.name);
    // Independent of the implementation: Left to spend is income dated on or before today.
    const income = ledger.transactions.filter((entry) => entry.kind === "income" && entry.date.startsWith(item.month) && entry.date <= item.today);
    assert.equal(summary.recorded.income, income.reduce((sum, entry) => sum + entry.share, 0), item.name);
    // Only income moves: expenses and investments dated after today stay recorded (MAZ-139).
    const dated = (kind: string) => ledger.transactions.filter((entry) => entry.kind === kind && entry.date.startsWith(item.month)).reduce((sum, entry) => sum + entry.share, 0);
    assert.equal(summary.recorded.expense, dated("expense"), item.name);
    assert.equal(summary.recorded.investment, dated("investment"), item.name);
    for (const id of item.expected.expectedIds) assert.ok(isExpected(ledger.transactions.find((entry) => entry.id === id)!, item.today), id);
    // The entry never changes: projected is the same whatever today is.
    assert.deepEqual(summary.projected, summarizeMonth(ledger, item.month, { today: "2000-01-01" }).projected, item.name);
  }
});

test("month-review fixtures: the monthly recap counts recorded entries at your share and compares with what came before", () => {
  const golden = parse(MonthReviews, "month-review.json");
  const names = golden.cases.map((item) => item.name);
  assert.ok(names.some((name) => name.startsWith("a month with no entries")) && names.some((name) => name.startsWith("a month with only previews")));
  for (const item of golden.cases) {
    const ledger = golden.ledgers[item.ledger]!;
    const projection = golden.projections[item.projection]! as ProjectedExpense[];
    const review = monthReview(ledgerWithHouseholds(ledger, projection), item.month, { today: item.today });
    assert.deepEqual(JSON.parse(JSON.stringify(review)), item.expected, item.name);
    // Independent checks: never ±∞, a "New" category had nothing before, shared rows in another currency never count.
    for (const change of review.biggestChanges) {
      assert.ok(change.percent === null ? change.previous === 0 : Number.isFinite(change.percent), item.name);
    }
    assert.equal(review.split.othersPaid, review.split.total - review.split.share, item.name);
    const foreign = projection.filter((row) => row.householdCurrency !== ledger.currency).map((row) => `household:${row.householdId}:${row.id}`);
    assert.ok(review.shared.top === null || !foreign.includes(review.shared.top.id), item.name);
    if (review.previous.spent === null) assert.deepEqual(review.biggestChanges, [], item.name);
  }
  for (const item of golden.banner) assert.equal(reviewBannerMonth(item.today), item.month, item.today);
});

test("shared-categories fixtures: a shared expense counts under the personal expense category of the same name", () => {
  const golden = parse(SharedCategories, "shared-categories.json");
  const rows: ProjectedExpense[] = golden.projection.map((item) => ({
    ...item, householdName: "Household", householdCurrency: golden.ledger.currency, title: item.id, note: "", payerUserId: "payer",
  }));
  const view = ledgerWithHouseholds(golden.ledger, rows);
  for (const item of golden.projection) {
    const entry = view.transactions.find((candidate) => candidate.id === `household:${item.householdId}:${item.id}`)!;
    assert.equal(entry.categoryId, golden.expected.categoryIds[item.id], item.id);
    assert.equal(sharedCategoryId(golden.ledger.categories, item.category), golden.expected.categoryIds[item.id], item.id);
  }
  assert.deepEqual(view.categories.slice(0, golden.ledger.categories.length), golden.ledger.categories);
  assert.deepEqual(view.categories.slice(golden.ledger.categories.length), golden.expected.addedCategories);
  const spending: Record<string, number> = {};
  const recorded = monthBreakdown(view, golden.month, { today: `${golden.month}-31` }).recordedEntries.filter((entry) => entry.kind === "expense");
  for (const entry of recorded) spending[entry.categoryId] = (spending[entry.categoryId] ?? 0) + entry.share;
  assert.deepEqual(spending, golden.expected.spending);
  // Independent of the implementation: one row per name for a personal match, by look otherwise.
  const byName = new Set(Object.keys(golden.expected.spending).map((id) => view.categories.find((category) => category.id === id)!.name.trim().toLowerCase()));
  assert.equal(byName.size, Object.keys(golden.expected.spending).length);
});

test("fixture manifest hashes every shared fixture and names each consumer", () => {
  const golden = parse(Manifest, "manifest.json");
  const files = readdirFixtures();
  assert.deepEqual(golden.fixtures.map((item) => item.file), files, "every fixture is in the manifest");
  for (const item of golden.fixtures) {
    assert.equal(sha256(text(item.file)), item.sha256, `${item.file} changed without regenerating the manifest`);
    for (const path of [item.consumers.typescript, item.consumers.csharp, item.consumers.swift].flat())
      if (path.includes("/")) assert.ok(readFileSync(new URL(path, root)).length > 0, `${item.file} consumer ${path} exists`);
  }
});

function readdirFixtures(): string[] {
  return readdirSync(new URL("contracts/fixtures/", root)).filter((name) => /^[a-z-]+\.json$/.test(name) && name !== "manifest.json").sort();
}

test("golden fixtures regenerate byte-for-byte in any time zone", () => {
  const files = generated();
  for (const [name, content] of Object.entries(files)) assert.equal(content, text(name).replace(/\r\n/g, "\n"), name);
  assert.equal(manifest(files), text("manifest.json").replace(/\r\n/g, "\n"));
  for (const zone of ["Pacific/Kiritimati", "America/St_Johns", "Australia/Lord_Howe"]) {
    const run = spawnSync(process.execPath, ["--experimental-strip-types", "--no-warnings", "apps/web/scripts/fixtures/generate-golden.ts", "--check"], {
      cwd: root, env: { ...process.env, TZ: zone }, encoding: "utf8",
    });
    assert.equal(run.status, 0, `${zone}: ${run.stderr}`);
  }
});

test("full-stack seeds are well formed, sanitized and internally consistent", () => {
  const seeds = parse(Seeds, "full-stack-seeds.json");
  const raw = text("full-stack-seeds.json");
  // Synthetic data only: no addresses, tokens or passwords live in the fixture.
  assert.doesNotMatch(raw, /@(?!penny\.test)[a-z0-9.-]+\.[a-z]{2,}/i);
  assert.doesNotMatch(raw, /"(password|token|code)"\s*:/);
  for (const scenario of seeds.scenarios) {
    const defined = { user: new Set(scenario.users), household: new Set<string>(), expense: new Set<string>(), invite: new Set<string>() };
    for (const step of scenario.steps) {
      if ("as" in step) assert.ok(defined.user.has(step.as), `${scenario.name}: unknown alias ${step.as}`);
      const refs = JSON.stringify(step).match(/\$(user|household|expense):[a-z0-9-]+/g) ?? [];
      for (const ref of refs) {
        const [kind, name] = ref.slice(1).split(":") as ["user" | "household" | "expense", string];
        assert.ok(defined[kind].has(name), `${scenario.name}: ${ref} used before it is defined`);
      }
      if ("createHousehold" in step) defined.household.add(step.createHousehold.ref);
      if ("createTrip" in step) defined.household.add(step.createTrip.ref);
      if ("invite" in step) {
        assert.ok(defined.household.has(step.invite.household));
        defined.invite.add(step.invite.ref);
      }
      if ("join" in step) assert.ok(defined.invite.has(step.join.invite));
      if ("linkTrip" in step) assert.ok(defined.household.has(step.linkTrip.household), `${scenario.name}: trip ${step.linkTrip.household} is created first`);
      if ("expense" in step) defined.expense.add(step.expense.ref);
    }
    for (const item of scenario.searchExpectations ?? []) {
      assert.ok(defined.user.has(item.as));
      assert.equal(item.keys.length, item.matches.length, item.why);
      for (const key of [...item.keys, ...item.excludes]) {
        const expense = /^shared:\$expense:(.+)$/.exec(key)?.[1];
        if (expense) assert.ok(defined.expense.has(expense), `${key} is seeded`);
      }
    }
  }
});

test("pending offline edits produce the published local search results", () => {
  const scenario = parse(Seeds, "full-stack-seeds.json").scenarios.find((item) => item.pendingEdits)!;
  const pending = scenario.pendingEdits!;
  // The server ledger after the seed: the last full ledger plus renames.
  const ledger = structuredClone([...scenario.steps].reverse().find((step) => "ledger" in step && step.as === pending.as)) as { ledger: Ledger };
  for (const step of scenario.steps)
    if ("rename" in step && step.as === pending.as)
      for (const [kind, names] of Object.entries(step.rename))
        for (const item of ledger.ledger[kind as "categories"]) if (item.id in names) item.name = names[item.id];
  const local = applyPendingEdits(ledger.ledger, pending) as Ledger;
  assert.equal(ledgerWriteSchema.safeParse({ revision: 0, ledger: local }).success, true);
  const month = scenario.clock.slice(0, 7);
  for (const item of pending.localSearch) {
    const selected = selectTransactions(local, { month, period: "month", filter: "all", search: item.query, page: 0 });
    assert.deepEqual(selected.visibleEntries.map((entry) => entry.id), item.expectedIds, item.query);
  }
});

test("redesign states cover all 311 cards with seeded, consistent data", () => {
  const states = parse(Redesign, "redesign-states.json");
  const baseline = JSON.parse(readFileSync(new URL("contracts/design-baseline.json", root), "utf8"));
  const seeds = parse(Seeds, "full-stack-seeds.json");
  assert.deepEqual(states.palettes, baseline.appearances);
  assert.deepEqual(states.palettes, Object.keys(baseline.tokens.palettes));
  assert.deepEqual(states.states.map((item) => item.specimen), baseline.specimens.map((item: { id: string }) => item.id));
  for (const state of states.states) {
    const specimen = baseline.specimens.find((item: { id: string }) => item.id === state.specimen);
    assert.equal(state.platform, specimen.platform);
    // A card drawn in dark (Home · Dark, the receipt viewer) pins it; every other card is captured in both.
    if (specimen.theme !== "light") assert.deepEqual(state.appearances, [specimen.theme]);
    else assert.deepEqual(state.appearances, states.palettes, `${state.specimen} renders in light and dark`);
    if (state.scenario === null) assert.ok(state.client, `${state.specimen} without a scenario is a client-only state`);
    else {
      const scenario = seeds.scenarios.find((item) => item.name === state.scenario);
      assert.ok(scenario, `${state.specimen}: scenario ${state.scenario}`);
      assert.ok(scenario.users.includes(state.as!), `${state.specimen}: alias ${state.as}`);
    }
    if (state.totals) assert.ok(states.totals[state.totals]);
  }
  for (const required of ["iphone-payment-stale", "iphone-save-error", "iphone-offline", "iphone-home-dark"])
    assert.ok(states.states.some((item) => item.specimen === required && (item.fault || item.staleWrite || item.appearances.length === 1)));

  // Recorded and projected totals recomputed from the seed itself.
  const scenario = seeds.scenarios.find((item) => item.name === "searchable-household")!;
  const total = states.totals["alex-2026-10"];
  const month = "2026-10";
  const ledger = ([...scenario.steps].reverse().find((step) => "ledger" in step && step.as === "alex") as { ledger: Ledger }).ledger;
  assert.equal(total.today, dateKeyIn(new Date(total.clock), total.timeZone));
  assert.deepEqual(total.expected, [], "none of alex's October income is dated after today");
  const sum = (kind: string) => ledger.transactions.filter((entry) => entry.kind === kind && entry.date.startsWith(month)).reduce((acc, entry) => acc + entry.share, 0);
  // Members on the expense date: everyone who joined before it and had not left.
  const members = (when: string) => when < "2026-10-02" ? ["alex", "bea", "cam"] : ["alex", "bea"];
  let shared = 0;
  for (const step of scenario.steps) {
    if (!("expense" in step)) continue;
    const body = step.expense.body as { date: string; totalCents: number; splitMode: string; allocations?: { userId: string; amountCents: number }[] };
    if (!body.date.startsWith(month)) continue;
    const splits = body.splitMode === "equal"
      ? calculateHouseholdSplits(body.totalCents, { mode: "equal", memberIds: members(body.date) })
      : body.allocations!.map((item) => ({ userId: item.userId.replace("$user:", ""), amountCents: item.amountCents }));
    shared += splits.find((item) => item.userId === "alex")?.amountCents ?? 0;
  }
  assert.deepEqual(total.recorded, { expenseCents: sum("expense") + shared, incomeCents: sum("income"), investmentCents: sum("investment") });
  const scheduled = total.scheduled.reduce((acc, item) => acc + item.shareCents, 0);
  assert.deepEqual(total.projected, { ...total.recorded, expenseCents: total.recorded.expenseCents + scheduled });
  const gym = ledger.recurring.find((rule) => rule.id === "r-gym")!;
  assert.deepEqual(total.scheduled.find((item) => item.source === "personal"), { source: "personal", title: gym.title, date: gym.nextDate, shareCents: gym.share });
});

test("redesign totals with future-dated income: recorded stops at today in the person's time zone", () => {
  // MAZ-136, recomputed from the seed without the domain rule: Left to spend counts income dated
  // on or before today; income after it is expected; expenses and investments are all recorded.
  const states = parse(Redesign, "redesign-states.json");
  const seeds = parse(Seeds, "full-stack-seeds.json");
  const total = states.totals["dana-2026-10"]!;
  const scenario = seeds.scenarios.find((item) => item.name === "future-income")!;
  assert.equal(total.clock, scenario.clock);
  assert.equal(total.today, dateKeyIn(new Date(total.clock), total.timeZone));
  assert.notEqual(total.today, total.clock.slice(0, 10), "the time zone moves today off the UTC date");
  const month = total.today.slice(0, 7);
  const ledger = ([...scenario.steps].reverse().find((step) => "ledger" in step && step.as === "dana") as { ledger: Ledger }).ledger;
  const inMonth = ledger.transactions.filter((entry) => entry.date.startsWith(month));
  const sum = (entries: Ledger["transactions"]) => entries.reduce((acc, entry) => acc + entry.share, 0);
  const income = inMonth.filter((entry) => entry.kind === "income");
  assert.deepEqual(total.recorded, {
    expenseCents: sum(inMonth.filter((entry) => entry.kind === "expense")),
    incomeCents: sum(income.filter((entry) => entry.date <= total.today)),
    investmentCents: sum(inMonth.filter((entry) => entry.kind === "investment")),
  });
  assert.ok(inMonth.some((entry) => entry.kind === "expense" && entry.date > total.today), "a future-dated expense stays recorded");
  assert.ok(income.some((entry) => entry.date === total.today), "income dated today is recorded");
  assert.deepEqual(total.expected, income.filter((entry) => entry.date > total.today).map((entry) => ({ title: entry.title, date: entry.date, shareCents: entry.share })));
  const pay = ledger.recurring.find((rule) => rule.id === "r-pay")!;
  assert.deepEqual(total.scheduled, [{ source: "personal", title: pay.title, date: pay.nextDate, shareCents: pay.share }]);
  assert.deepEqual(total.projected, { ...total.recorded, incomeCents: total.recorded.incomeCents + sum(income.filter((entry) => entry.date > total.today)) + pay.share });
});
