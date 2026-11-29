import AxeBuilder from "@axe-core/playwright";
import type { BrowserContext, Page } from "@playwright/test";
import { expect, motionOff, motionSettled, test } from "./test";

// Where a captured purchase goes (MAZ-291 phase 3) on the production build: the purchase dialog's
// Split page (Add to, Paid by, Equally / Amounts / Percent, shares that must add up, a trip in
// another currency) and Just me's head count, then the Inbox's Done list saying where each
// purchase went. /api is mocked with the cards' sample (Max in CAD; Apartment with Jo in CAD;
// the Lisbon trip with Jo, Mira and Sam in EUR at 1 EUR = 1.4612 CAD on Friday Nov 6).
// Synthetic data only.
//
// PENNY_MAZ291_CAPTURES=<dir> also writes the cards' screens (light and dark) to <dir> for the
// design review (docs/design/visual-acceptance.md); without it those captures are skipped.

const EMAIL = "max@example.test";
const at = (iso: string) => Date.parse(iso);
// Monday Nov 9, 3 PM in Toronto (the cards' day).
const NOW = at("2026-11-09T20:00:00Z");

test.use({ timezoneId: "America/Toronto", locale: "en-CA" });

const member = (userId: string, name: string, currency: string) => ({ userId, email: `${userId}@example.test`, joinedAt: 1_760_000_000_000, joinedOn: "2026-09-20", displayName: name, currency });
const ME = { ...member("you", "Max Falicoff", "CAD"), email: EMAIL };
const JO = member("jo", "Jo Silva", "CAD");
const MIRA = member("mira", "Mira Ito", "EUR");
const SAM = member("sam", "Sam Kim", "USD");
const APARTMENT = { id: "apartment", name: "Apartment", currency: "CAD", creatorId: "you", createdAt: 1_760_000_000_000, memberCount: 2 };
const LISBON = { id: "lisbon", name: "Lisbon", currency: "EUR", creatorId: "you", createdAt: 1_760_000_000_000, memberCount: 4, trip: { startDate: "2026-11-12", endDate: "2026-11-19" } };
const DETAILS: Record<string, unknown> = {
  apartment: { household: APARTMENT, members: [ME, JO] },
  lisbon: { household: LISBON, members: [ME, JO, MIRA, SAM] },
};

/** Rates as the server answers them: how many `base` units one unit of each currency is worth (ECB, Friday Nov 6). */
const RATES: Record<string, Record<string, string>> = {
  CAD: { EUR: "1.4612", USD: "1.3742" },
  EUR: { CAD: "0.684369", USD: "0.9405" },
};
const ratesFor = (base: string, date: string) => {
  const provisional = date > "2026-11-08";
  return { enabled: true, source: "European Central Bank", base, date, rateDate: "2026-11-06", provisional, latestDate: "2026-11-06", rates: RATES[base] ?? {} };
};

const category = { groceries: { name: "Groceries", icon: "basket-outline", color: "#3A9E8F" }, transport: { name: "Transport", icon: "airplane-outline", color: "#678DB1" } };

const LEDGER = {
  version: 4,
  currency: "CAD",
  accounts: [
    { id: "visa", name: "Visa", type: "credit" },
    { id: "amex", name: "Amex", type: "credit" },
  ],
  trips: [{ id: "montreal", name: "Montréal weekend", startDate: "2026-12-04", endDate: "2026-12-06" }],
  categories: [
    { id: "groceries", name: "Groceries", icon: "basket-outline", color: "#3A9E8F", kind: "expense" },
    { id: "food", name: "Food & drinks", icon: "cafe-outline", color: "#E47850", kind: "expense" },
    { id: "home", name: "Home", icon: "home-outline", color: "#4F86E8", kind: "expense" },
    { id: "fun", name: "Fun", icon: "musical-notes-outline", color: "#7C9A3C", kind: "expense" },
    { id: "transport", name: "Transport", icon: "airplane-outline", color: "#678DB1", kind: "expense" },
  ],
  transactions: [
    { id: "old-metro", title: "Metro", kind: "expense", total: 4210, share: 4210, categoryId: "groceries", date: "2026-10-30", note: "" },
    { id: "old-steam", title: "Steam", kind: "expense", total: 1999, share: 1999, categoryId: "fun", date: "2026-10-12", note: "" },
    { id: "old-mill", title: "Mill St. Coffee", kind: "expense", total: 525, share: 525, categoryId: "food", date: "2026-10-28", note: "" },
    { id: "old-tap", title: "TAP Air Portugal", kind: "expense", total: 9000, share: 9000, categoryId: "transport", date: "2026-09-02", note: "" },
    { id: "old-home", title: "IKEA", kind: "expense", total: 8000, share: 8000, categoryId: "home", date: "2026-10-02", note: "" },
    { id: "old-food", title: "Lunch", kind: "expense", total: 1500, share: 1500, categoryId: "food", date: "2026-10-03", note: "" },
  ] as Record<string, unknown>[],
  recurring: [],
};

type Purchase = {
  id: string;
  merchant: string;
  amount: number;
  currency: string;
  card: string | null;
  capturedAt: number;
  createdAt: number;
  status: "to_review" | "done";
  outcome: string | null;
  entryId: string | null;
  householdId: string | null;
  resolvedAt: number | null;
};
const purchase = (id: string, merchant: string, amount: number, currency: string, card: string | null, capturedAt: string, extra: Partial<Purchase> = {}): Purchase => ({
  id: id.padStart(32, "0"),
  merchant,
  amount,
  currency,
  card,
  capturedAt: at(capturedAt),
  createdAt: at(capturedAt),
  status: "to_review",
  outcome: null,
  entryId: null,
  householdId: null,
  resolvedAt: null,
  ...extra,
});

/** To review, as on web-capture-split-shares: Mill St. Coffee, Metro and Steam. */
const TO_REVIEW = () => [
  purchase("1", "Mill St. Coffee", 675, "CAD", "Visa ··4412", "2026-11-09T13:05:00Z"),
  purchase("2", "Metro", 5418, "CAD", "Visa ··4412", "2026-11-08T23:40:00Z"),
  purchase("3", "Steam", 3499, "USD", "Amex ··1008", "2026-11-08T02:14:00Z"),
];

/** Done, as on web-capture-added: three handled today, two earlier. */
const DONE = () => [
  purchase("11", "Metro", 5418, "CAD", "Visa ··4412", "2026-11-08T23:40:00Z", { status: "done", outcome: "added", entryId: "exp-metro", householdId: "apartment", resolvedAt: at("2026-11-09T19:00:00Z") }),
  purchase("12", "Steam", 3499, "USD", "Amex ··1008", "2026-11-08T02:14:00Z", { status: "done", outcome: "added", entryId: "steam-entry", resolvedAt: at("2026-11-09T18:58:00Z") }),
  purchase("13", "Mill St. Coffee", 675, "CAD", "Visa ··4412", "2026-11-09T13:05:00Z", { status: "done", outcome: "added", entryId: "mill-entry", resolvedAt: at("2026-11-09T18:55:00Z") }),
  purchase("14", "TAP Air Portugal", 41260, "CAD", "Visa ··4412", "2026-11-02T15:00:00Z", { status: "done", outcome: "added", entryId: "exp-tap", householdId: "lisbon", resolvedAt: at("2026-11-03T15:00:00Z") }),
  purchase("15", "App Store", 139, "CAD", "Amex ··1008", "2026-10-30T15:00:00Z", { status: "done", outcome: "discarded", resolvedAt: at("2026-10-31T15:00:00Z") }),
];

const DONE_ENTRIES = [
  { id: "steam-entry", title: "Steam", kind: "expense", total: 4808, share: 4808, categoryId: "fun", accountId: "amex", date: "2026-11-06", note: "", originalAmount: 3499, originalCurrency: "USD", rate: "1.3742", rateStatus: "published", rateDate: "2026-11-06" },
  { id: "mill-entry", title: "Mill St. Coffee", kind: "expense", total: 675, share: 675, categoryId: "food", accountId: "visa", date: "2026-11-09", note: "", receipt: { id: "r-mill", name: "receipt.pdf", mime: "application/pdf", uri: "/api/receipts/r-mill" } },
];

const sharedExpense = (id: string, householdId: string, title: string, totalCents: number, splits: { userId: string; amountCents: number }[], extra: Record<string, unknown> = {}) => ({
  id,
  householdId,
  title,
  date: "2026-11-08",
  totalCents,
  payerUserId: "you",
  splitMode: "equal",
  category: category.groceries,
  note: "",
  splits,
  revision: 1,
  createdBy: "you",
  createdAt: NOW,
  updatedBy: "you",
  updatedAt: NOW,
  payments: [],
  paymentsClosed: false,
  ...extra,
});

const EXPENSES: Record<string, ReturnType<typeof sharedExpense>> = {
  "exp-metro": sharedExpense("exp-metro", "apartment", "Metro", 5418, [
    { userId: "you", amountCents: 2709 },
    { userId: "jo", amountCents: 2709 },
  ]),
  "exp-tap": sharedExpense(
    "exp-tap",
    "lisbon",
    "TAP Air Portugal",
    28237,
    [
      { userId: "you", amountCents: 7060 },
      { userId: "jo", amountCents: 7059 },
      { userId: "mira", amountCents: 7059 },
      { userId: "sam", amountCents: 7059 },
    ],
    {
      date: "2026-11-02",
      category: category.transport,
      originalAmount: 41260,
      originalCurrency: "CAD",
      rate: "0.684369",
      rateStatus: "published",
      rateDate: "2026-11-02",
      home: { currency: "CAD", totalCents: 41260, shareCents: 10315 },
    },
  ),
};

interface Server {
  revision: number;
  ledger: typeof LEDGER;
  purchases: Purchase[];
  posted: { householdId: string; body: Record<string, unknown> }[];
  resolutions: { id: string; body: Record<string, unknown> }[];
  reopened: string[];
}

async function mockApi(context: BrowserContext, purchases: Purchase[], entries: Record<string, unknown>[] = []): Promise<Server> {
  const server: Server = { revision: 3, ledger: { ...structuredClone(LEDGER), transactions: [...structuredClone(LEDGER.transactions), ...structuredClone(entries)] }, purchases, posted: [], resolutions: [], reopened: [] };
  await context.route("**/api/**", async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname;
    if (path === "/api/info") return route.fulfill({ json: { name: "penny", version: "2.7.0-e2e" } });
    if (path === "/api/auth/me") return route.fulfill({ json: { email: EMAIL, userId: "you", displayName: "Max Falicoff" } });
    if (path === "/api/auth/oidc") return route.fulfill({ json: { enabled: false, providers: [] } });
    if (path === "/api/receipt-email") return route.fulfill({ json: { enabled: true, domain: "receipts.example", address: null } });
    if (path === "/api/receipt-inbox") {
      const items =
        url.searchParams.get("status") === "attached"
          ? []
          : [
              { id: "e1".padStart(32, "0"), from: `"Mill St. Coffee" <hello@millst.example>`, subject: "Your receipt from Mill St. Coffee", receivedAt: at("2026-11-09T13:06:00Z"), status: "to_attach", senderVerified: true, expiresAt: NOW + 86_400_000 * 20, attachedAt: null, files: [{ receiptId: "f1".padStart(32, "0"), kind: "email", name: "Email PDF", mime: "application/pdf", sizeBytes: 2048, linked: false, uri: "/api/receipts/x" }] },
              { id: "e2".padStart(32, "0"), from: `"Acme Store" <billing@acme.example>`, subject: "Your Acme Store receipt for order 4412", receivedAt: at("2026-11-06T15:00:00Z"), status: "to_attach", senderVerified: true, expiresAt: NOW + 86_400_000 * 20, attachedAt: null, files: [{ receiptId: "f2".padStart(32, "0"), kind: "email", name: "Email PDF", mime: "application/pdf", sizeBytes: 2048, linked: false, uri: "/api/receipts/y" }, { receiptId: "f3".padStart(32, "0"), kind: "attachment", name: "invoice.pdf", mime: "application/pdf", sizeBytes: 2048, linked: false, uri: "/api/receipts/z" }] },
            ];
      return route.fulfill({ json: { items, next: null } });
    }
    if (path === "/api/rates") return route.fulfill({ json: ratesFor(url.searchParams.get("base") ?? "CAD", url.searchParams.get("date") ?? "2026-11-09") });
    if (path === "/api/households") return route.fulfill({ json: { households: [APARTMENT, LISBON] } });
    if (path === "/api/households/projection") return route.fulfill({ json: { transactions: [], scheduled: [] } });
    const household = /^\/api\/households\/(apartment|lisbon)(\/.*)?$/.exec(path);
    if (household) {
      const [, hid = "", rest = ""] = household;
      if (rest === "") return route.fulfill({ json: DETAILS[hid] });
      if (rest === "/expenses" && request.method() === "POST") {
        const body = request.postDataJSON() as Record<string, unknown>;
        server.posted.push({ householdId: hid, body });
        return route.fulfill({ status: 201, json: { expense: { ...sharedExpense("exp-new", hid, String(body["title"]), Number(body["totalCents"]), []), ...body, id: "exp-new" } } });
      }
      const one = /^\/expenses\/([\w-]+)$/.exec(rest);
      if (one) {
        const expense = EXPENSES[one[1] ?? ""];
        return expense ? route.fulfill({ json: { expense } }) : route.fulfill({ status: 404, json: { error: "Not found." } });
      }
      if (rest === "/expenses") return route.fulfill({ json: { expenses: Object.values(EXPENSES).filter((expense) => expense.householdId === hid) } });
      if (rest.startsWith("/months/")) {
        const month = rest.slice("/months/".length);
        const balances = hid === "apartment" ? [{ userId: "you", balanceCents: 14200 }, { userId: "jo", balanceCents: -14200 }] : [];
        return route.fulfill({ json: { month, expenses: [], reimbursements: [], balances, suggestions: [], overdue: false, overdueMonths: [] } });
      }
      if (rest === "/trip-settlement") return route.fulfill({ json: { reimbursements: [], balances: [], suggestions: [], overdue: false } });
      if (rest === "/recurring") return route.fulfill({ json: { rules: [] } });
      if (rest === "/audit") return route.fulfill({ json: { events: [] } });
    }
    if (path === "/api/ledger") {
      if (request.method() === "PUT") {
        const body = request.postDataJSON() as { revision: number; ledger: typeof LEDGER };
        if (body.revision !== server.revision) return route.fulfill({ status: 409, json: { error: "The ledger changed.", code: "ledger.conflict" } });
        server.revision += 1;
        server.ledger = body.ledger;
      }
      return route.fulfill({ json: { revision: server.revision, ledger: server.ledger } });
    }
    if (path === "/api/v1/search/transactions") return route.fulfill({ json: { version: 1, items: [], totalCount: 0, nextCursor: null } });
    if (path === "/api/purchase-inbox/cards") {
      return route.fulfill({
        json: {
          cards: [
            { card: "Visa ··4412", accountId: "visa" },
            { card: "Amex ··1008", accountId: "amex" },
          ],
        },
      });
    }
    if (path === "/api/purchase-inbox") {
      const status = url.searchParams.get("status") ?? "to_review";
      const items = server.purchases.filter((item) => item.status === status).sort((a, b) => (status === "done" ? (b.resolvedAt ?? 0) - (a.resolvedAt ?? 0) : b.capturedAt - a.capturedAt));
      return route.fulfill({ json: { items, next: null } });
    }
    const action = /^\/api\/purchase-inbox\/([0-9a-f]{32})\/(resolve|reopen)$/.exec(path);
    const item = action ? server.purchases.find((candidate) => candidate.id === action[1]) : undefined;
    if (action && item) {
      if (action[2] === "reopen") {
        server.reopened.push(item.id);
        Object.assign(item, { status: "to_review", outcome: null, entryId: null, householdId: null, resolvedAt: null });
      } else {
        const body = request.postDataJSON() as Record<string, unknown>;
        server.resolutions.push({ id: item.id, body });
        Object.assign(item, { status: "done", outcome: body["outcome"], entryId: body["entryId"] ?? null, householdId: body["householdId"] ?? null, resolvedAt: Date.now() });
      }
      return route.fulfill({ json: item });
    }
    return route.fulfill({ status: 404, json: { error: "API route not found." } });
  });
  return server;
}

async function openInbox(page: Page, status: "to_review" | "done" = "to_review") {
  await page.clock.setFixedTime(NOW);
  await page.goto(`/receipts?status=${status}`);
  await expect(page.getByRole("heading", { level: 1, name: "Inbox" })).toBeVisible();
}

async function openMetro(page: Page) {
  await openInbox(page);
  await page.getByRole("list", { name: "Purchases to review" }).getByRole("button", { name: /^Metro/ }).click();
  const sheet = page.getByRole("dialog", { name: "Purchase" });
  await expect(sheet.getByText("Suggested from your last Metro entry")).toBeVisible();
  await sheet.getByRole("button", { name: /^Split\s*Just me$/ }).click();
  await expect(sheet.getByLabel("Add to")).toBeVisible();
  return sheet;
}

test("a purchase in CAD goes to the Lisbon trip in euros by amounts, once the shares add up", async ({ context, page }) => {
  const server = await mockApi(context, TO_REVIEW());
  const sheet = await openMetro(page);
  await sheet.getByLabel("Add to").selectOption("lisbon");
  const add = sheet.getByRole("button", { name: /^Add to Lisbon/ });
  // Equally to start: four people, and what it counts as in the trip's balances.
  await expect(sheet.getByRole("list", { name: "Shares" }).getByRole("listitem")).toHaveCount(4);
  await expect(sheet.getByText("Recorded in CAD, as you paid. In Lisbon's balances it counts as €37.08 (1 EUR = 1.4612 CAD, Nov 6), so Jo, Mira and Sam owe you €27.81 between them.")).toBeVisible();
  await expect(add).toBeEnabled();

  // Amounts start from the equal split; changing them leaves the rest to fix, and Add waits.
  await sheet.getByRole("radio", { name: "Amounts" }).check();
  await expect(sheet.getByLabel("Your share in CAD")).toHaveValue("13.54");
  await sheet.getByLabel("Your share in CAD").fill("20.00");
  await sheet.getByLabel("Jo's share in CAD").fill("10.00");
  await sheet.getByLabel("Mira's share in CAD").fill("10.00");
  await sheet.getByLabel("Sam's share in CAD").fill("10.00");
  await expect(sheet.getByText("$50.00 of $54.18")).toBeVisible();
  await expect(sheet.getByText("$4.18 left to assign. The shares have to add up to $54.18.")).toBeVisible();
  await expect(sheet.getByText("Recorded in CAD. In Lisbon's balances it counts as €37.08 (1 EUR = 1.4612 CAD, Nov 6).")).toBeVisible();
  await expect(add).toBeDisabled();
  // The Split page passes axe; contrast inside the dialog is the design kit's (e2e/a11y-known.json), as in purchase-inbox.spec.ts.
  await motionSettled(page);
  const tags = ["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"];
  expect((await new AxeBuilder({ page }).include("[role=dialog]").withTags(tags).disableRules(["color-contrast"]).analyze()).violations.map((violation) => violation.id)).toEqual([]);
  await page.keyboard.press("ControlOrMeta+Enter");
  expect(server.posted).toHaveLength(0);

  await sheet.getByLabel("Jo's share in CAD").fill("11.40");
  await sheet.getByLabel("Mira's share in CAD").fill("11.39");
  await sheet.getByLabel("Sam's share in CAD").fill("11.39");
  await expect(sheet.getByText("Adds up")).toBeVisible();
  await expect(sheet.getByRole("status").filter({ hasText: "Your share · in your spending" })).toContainText("$20.00");
  await expect(add).toBeEnabled();
  await add.click();
  await expect(sheet).toBeHidden();
  await expect.poll(() => server.posted.length).toBe(1);
  const posted = server.posted[0];
  expect(posted?.householdId).toBe("lisbon");
  expect(posted?.body).toMatchObject({ title: "Metro", totalCents: 3708, originalAmount: 5418, originalCurrency: "CAD", rate: "0.684369", rateStatus: "published", rateDate: "2026-11-06", splitMode: "exact", payerUserId: "you", accountId: "visa", date: "2026-11-08" });
  const allocations = posted?.body["allocations"] as { userId: string; amountCents: number }[];
  expect(allocations.reduce((sum, item) => sum + item.amountCents, 0)).toBe(3708);
  expect(allocations.find((item) => item.userId === "you")?.amountCents).toBe(1369);
  await expect.poll(() => server.resolutions[0]?.body).toMatchObject({ outcome: "added", entryId: "exp-new", householdId: "lisbon" });
});

test("a purchase split equally in Apartment says who owes whom, and Jo can be the one who paid", async ({ context, page }) => {
  const server = await mockApi(context, TO_REVIEW());
  const sheet = await openMetro(page);
  await sheet.getByLabel("Add to").selectOption("apartment");
  await expect(sheet.getByText("Jo owes you $27.09. The expense is added to Apartment for both of you.")).toBeVisible();
  await sheet.getByLabel("Paid by").selectOption("jo");
  await expect(sheet.getByText("You owe Jo $27.09. The expense is added to Apartment for both of you.")).toBeVisible();
  await sheet.getByRole("radio", { name: "Percent" }).check();
  await sheet.getByLabel("Your share in percent").fill("40");
  await expect(sheet.getByText("10% left to assign. The percentages have to add up to 100%.")).toBeVisible();
  await sheet.getByLabel("Jo's share in percent").fill("60");
  await expect(sheet.getByText("You owe Jo $21.67. The expense is added to Apartment for both of you.")).toBeVisible();
  await sheet.getByRole("button", { name: /^Add to Apartment/ }).click();
  await expect.poll(() => server.posted.length).toBe(1);
  const body = server.posted[0]?.body ?? {};
  expect(body).toMatchObject({ totalCents: 5418, payerUserId: "jo", splitMode: "percent", allocations: [{ userId: "you", percentBasisPoints: 4000 }, { userId: "jo", percentBasisPoints: 6000 }] });
  // Your account is private: it isn't sent when someone else paid. Same currency: nothing about another one.
  expect(body).not.toHaveProperty("accountId");
  expect(body).not.toHaveProperty("originalAmount");
});

test("Just me keeps the purchase personal, split 3 ways with only your share in your spending", async ({ context, page }) => {
  const server = await mockApi(context, TO_REVIEW());
  const sheet = await openMetro(page);
  await expect(sheet.getByText("All yours: the whole $54.18 counts toward your spending.")).toBeVisible();
  await sheet.getByRole("radio", { name: "Equally" }).check();
  await sheet.getByRole("button", { name: "More people" }).click();
  await expect(sheet.getByLabel("People, including you")).toHaveValue("3");
  await expect(sheet.getByRole("status").filter({ hasText: "Your share · in your spending" })).toContainText("$18.06");
  await expect(sheet.getByText("Split 3 ways with people outside Penny. Only your share counts toward your spending; the $54.18 total stays on the entry.")).toBeVisible();
  await sheet.getByRole("button", { name: /^Add expense/ }).click();
  await expect(sheet).toBeHidden();
  await expect.poll(() => server.resolutions.length).toBe(1);
  const entryId = server.resolutions[0]?.body["entryId"];
  await expect.poll(() => server.ledger.transactions.find((entry) => entry["id"] === entryId)).toMatchObject({ title: "Metro", total: 5418, share: 1806, participants: 3, accountId: "visa" });
  expect(server.posted).toHaveLength(0);
});

test("Done says where each purchase went, shows its entry, and puts one back in To review", async ({ context, page }) => {
  const server = await mockApi(context, DONE(), DONE_ENTRIES);
  await openInbox(page, "done");
  const today = page.getByRole("list", { name: "Purchases handled today" });
  const earlier = page.getByRole("list", { name: "Purchases handled earlier" });
  await expect(today.getByRole("button", { name: /^Metro/ })).toContainText("Added to Apartment");
  await expect(today.getByRole("button", { name: /^Metro/ })).toContainText("· yours $27.09");
  await expect(today.getByRole("button", { name: /^Steam/ })).toContainText("Added to your spending");
  await expect(today.getByRole("button", { name: /^Steam/ })).toContainText("US$34.99");
  await expect(today.getByRole("button", { name: /^Mill St\. Coffee/ })).toContainText("Added with its emailed receipt");
  await expect(earlier.getByRole("button", { name: /^TAP Air Portugal/ })).toContainText("Added to Lisbon");
  await expect(earlier.getByRole("button", { name: /^TAP Air Portugal/ })).toContainText("· yours $103.15");
  await expect(earlier.getByRole("button", { name: /^TAP Air Portugal/ })).toContainText("€282.37");
  await expect(earlier.getByRole("button", { name: /^App Store/ })).toContainText("Discarded");
  await expect(page.getByText("Select one to see its entry, or to put it back in To review.")).toBeVisible();
  await motionSettled(page);
  expect((await new AxeBuilder({ page }).include(".inbox").withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"]).analyze()).violations.map((violation) => [violation.id, violation.nodes.map((node) => node.target.join(" "))])).toEqual([]);

  await earlier.getByRole("button", { name: /^App Store/ }).click();
  const dialog = page.getByRole("dialog", { name: "App Store" });
  await expect(dialog.getByRole("button", { name: "Show its entry" })).toHaveCount(0);
  await dialog.getByRole("button", { name: "Put back in To review" }).click();
  await expect(dialog).toBeHidden();
  await expect.poll(() => server.reopened).toEqual([DONE()[4]?.id]);
  await expect(earlier.getByRole("button", { name: /^App Store/ })).toHaveCount(0);

  await today.getByRole("button", { name: /^Metro/ }).click();
  await page.getByRole("dialog", { name: "Metro" }).getByRole("button", { name: "Show its entry" }).click();
  await expect(page).toHaveURL(/\/households\/apartment\/expenses\/exp-metro/);
});

// ---------- card captures for the design review (PENNY_MAZ291_CAPTURES) ----------

const captures = process.env.PENNY_MAZ291_CAPTURES;
const suffix = process.env.PENNY_MAZ291_SUFFIX ?? "";

async function capture(page: Page, name: string, scheme: "light" | "dark") {
  await page.waitForTimeout(800);
  await page.mouse.move(1, 1);
  await page.screenshot({ path: `${captures ?? ""}/${name}${suffix}.${scheme}.png` });
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(`purchase split card captures (${scheme})`, () => {
    test.skip(!captures, "Set PENNY_MAZ291_CAPTURES to a directory to capture the cards.");
    test.use({ colorScheme: scheme, viewport: { width: 1440, height: 900 }, deviceScaleFactor: 2 });

    test("web cards", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "web-* cards are desktop captures.");
      await motionOff(page);
      await mockApi(context, [...TO_REVIEW(), ...DONE()], DONE_ENTRIES);
      await openInbox(page);
      const purchases = page.getByRole("list", { name: "Purchases to review" });
      await purchases.getByRole("button", { name: /^Metro/ }).click();
      const sheet = page.getByRole("dialog", { name: "Purchase" });
      await expect(sheet.getByText("Suggested from your last Metro entry")).toBeVisible();
      await sheet.getByRole("button", { name: /^Split\s*Just me$/ }).click();
      await sheet.getByLabel("Add to").selectOption("lisbon");
      await sheet.getByRole("radio", { name: "Amounts" }).check();
      await sheet.getByLabel("Your share in CAD").fill("20.00");
      await sheet.getByLabel("Jo's share in CAD").fill("10.00");
      await sheet.getByLabel("Mira's share in CAD").fill("10.00");
      await sheet.getByLabel("Sam's share in CAD").fill("10.00");
      await expect(sheet.getByText("$4.18 left to assign. The shares have to add up to $54.18.")).toBeVisible();
      await capture(page, "web-capture-split-shares", scheme);
      await sheet.getByLabel("Add to").selectOption("");
      await sheet.getByRole("radio", { name: "Equally" }).check();
      await sheet.getByRole("button", { name: "More people" }).click();
      await expect(sheet.getByText("$18.06")).toBeVisible();
      await capture(page, "web-capture-split-personal", scheme);
      await page.keyboard.press("Escape");
      await page.goto("/receipts?status=done");
      await expect(page.getByText("App Store")).toBeVisible();
      await capture(page, "web-capture-added", scheme);
    });
  });
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(`purchase details card captures (${scheme})`, () => {
    test.skip(
      !captures,
      "Set PENNY_MAZ291_CAPTURES to a directory to capture the cards.",
    );
    test.use({ colorScheme: scheme, deviceScaleFactor: 2 });

    test("web-capture-add, web-capture-details and web-capture-details-phone", async ({
      context,
      page,
      isMobile,
    }) => {
      test.skip(isMobile, "The captures set their own viewport.");
      await motionOff(page);
      await mockApi(context, TO_REVIEW());
      // The cards' own size (1520×980).
      await page.setViewportSize({ width: 1520, height: 980 });
      await openInbox(page);
      const purchases = page.getByRole("list", { name: "Purchases to review" });
      await purchases.getByRole("button", { name: /^Steam/ }).click();
      await expect(
        page
          .getByRole("dialog", { name: "Purchase" })
          .getByText("Suggested from your last Steam entry"),
      ).toBeVisible();
      await capture(page, "web-capture-add", scheme);
      await page.keyboard.press("Escape");
      await purchases.getByRole("button", { name: /^Metro/ }).click();
      const sheet = page.getByRole("dialog", { name: "Purchase" });
      await sheet
        .getByRole("button", { name: /^Receipt, repeat, trip/ })
        .click();
      await expect(
        sheet.getByRole("button", { name: "Attach the Acme Store receipt" }),
      ).toBeVisible();
      await capture(page, "web-capture-details", scheme);
      await page.keyboard.press("Escape");
      await expect(sheet).toBeHidden();
      await page.setViewportSize({ width: 402, height: 874 });
      await purchases.getByRole("button", { name: /^Metro/ }).click();
      await page
        .getByRole("dialog", { name: "Purchase" })
        .getByRole("button", { name: /^Receipt, repeat, trip/ })
        .click();
      await expect(
        page
          .getByRole("dialog", { name: "Receipt, repeat, trip" })
          .getByRole("button", { name: "Attach a receipt from your inbox" }),
      ).toBeVisible();
      await capture(page, "web-capture-details-phone", scheme);
    });
  });
}
