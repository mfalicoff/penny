import AxeBuilder from "@axe-core/playwright";
import type { BrowserContext, Locator, Page } from "@playwright/test";
import { openExtras, SAVE } from "./entry";
import { expect, test } from "./test";

// One Split view (the purchase inbox's Split page) for Add entry, on the production build: the
// Split row and the Household row open it in a dialog over the form; Done on Just me writes the
// personal split, Done on a household hands what was typed to the shared expense form with who
// paid and the shares; the shared form's Household row opens it again. /api is mocked (Max in
// CAD; Apartment with Jo in CAD; the Lisbon trip with Jo, Mira and Sam in EUR at
// 1 CAD = 0.684369 EUR). Synthetic data only.
//
// PENNY_SPLIT_CAPTURES=<dir> also writes the Split view's screens to <dir> for review.

const EMAIL = "max@example.test";
const NOW = Date.parse("2026-11-09T20:00:00Z");
const CAPTURES = process.env["PENNY_SPLIT_CAPTURES"];

test.use({ timezoneId: "America/Toronto", locale: "en-CA" });

const member = (userId: string, name: string, currency: string) => ({ userId, email: `${userId}@example.test`, joinedAt: 1_760_000_000_000, joinedOn: "2026-09-20", displayName: name, currency });
const ME = { ...member("you", "Max Falicoff", "CAD"), email: EMAIL };
const APARTMENT = { id: "apartment", name: "Apartment", currency: "CAD", creatorId: "you", createdAt: 1_760_000_000_000, memberCount: 2 };
const LISBON = { id: "lisbon", name: "Lisbon", currency: "EUR", creatorId: "you", createdAt: 1_760_000_000_000, memberCount: 4, trip: { startDate: "2026-11-12", endDate: "2026-11-19" } };
const DETAILS: Record<string, unknown> = {
  apartment: { household: APARTMENT, members: [ME, member("jo", "Jo Silva", "CAD")] },
  lisbon: { household: LISBON, members: [ME, member("jo", "Jo Silva", "CAD"), member("mira", "Mira Ito", "EUR"), member("sam", "Sam Kim", "USD")] },
};
const RATES: Record<string, Record<string, string>> = { CAD: { EUR: "1.4612" }, EUR: { CAD: "0.684369" } };

const LEDGER = {
  version: 4,
  currency: "CAD",
  accounts: [{ id: "visa", name: "Visa", type: "credit" }],
  trips: [],
  categories: [
    { id: "groceries", name: "Groceries", icon: "basket-outline", color: "#3A9E8F", kind: "expense" },
    { id: "pay", name: "Salary", icon: "cash-outline", color: "#6C9C79", kind: "income" },
  ],
  transactions: [] as Record<string, unknown>[],
  recurring: [],
};

interface Server {
  revision: number;
  ledger: typeof LEDGER;
  posted: { householdId: string; body: Record<string, unknown> }[];
}

async function mockApi(context: BrowserContext): Promise<Server> {
  const server: Server = { revision: 3, ledger: structuredClone(LEDGER), posted: [] };
  await context.route("**/api/**", async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname;
    if (path === "/api/info") return route.fulfill({ json: { name: "penny", version: "2.7.0-e2e" } });
    if (path === "/api/auth/me") return route.fulfill({ json: { email: EMAIL, userId: "you", displayName: "Max Falicoff" } });
    if (path === "/api/auth/oidc") return route.fulfill({ json: { enabled: false, providers: [] } });
    if (path === "/api/receipt-email") return route.fulfill({ json: { enabled: false, domain: null, address: null } });
    if (path === "/api/receipt-inbox" || path === "/api/purchase-inbox") return route.fulfill({ json: { items: [], next: null } });
    if (path === "/api/purchase-inbox/cards") return route.fulfill({ json: { cards: [] } });
    if (path === "/api/rates") {
      const base = url.searchParams.get("base") ?? "CAD";
      const date = url.searchParams.get("date") ?? "2026-11-09";
      return route.fulfill({ json: { enabled: true, source: "European Central Bank", base, date, rateDate: "2026-11-06", provisional: false, latestDate: "2026-11-06", rates: RATES[base] ?? {} } });
    }
    if (path === "/api/households") return route.fulfill({ json: { households: [APARTMENT, LISBON] } });
    if (path === "/api/households/projection") return route.fulfill({ json: { transactions: [], scheduled: [] } });
    const household = /^\/api\/households\/(apartment|lisbon)(\/.*)?$/.exec(path);
    if (household) {
      const [, hid = "", rest = ""] = household;
      if (rest === "") return route.fulfill({ json: DETAILS[hid] });
      if (rest === "/expenses" && request.method() === "POST") {
        const body = request.postDataJSON() as Record<string, unknown>;
        server.posted.push({ householdId: hid, body });
        return route.fulfill({
          status: 201,
          json: { expense: { ...body, id: "exp-new", householdId: hid, splits: [], revision: 1, createdBy: "you", createdAt: NOW, updatedBy: "you", updatedAt: NOW, payments: [], paymentsClosed: false } },
        });
      }
      if (rest === "/expenses") return route.fulfill({ json: { expenses: [] } });
      if (rest.startsWith("/months/")) return route.fulfill({ json: { month: rest.slice("/months/".length), expenses: [], reimbursements: [], balances: [], suggestions: [], overdue: false, overdueMonths: [] } });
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
    return route.fulfill({ status: 404, json: { error: "API route not found." } });
  });
  return server;
}

async function openAdd(page: Page): Promise<Locator> {
  await page.clock.setFixedTime(NOW);
  await page.goto("/entries/new");
  const form = page.getByRole("dialog", { name: "New entry" });
  await expect(form.getByLabel("Title")).toBeVisible();
  return form;
}

const splitView = (page: Page) => page.getByRole("dialog", { name: "Split" });

async function capture(page: Page, name: string, project: string) {
  if (CAPTURES) await page.screenshot({ path: `${CAPTURES}/${name}-${project}.png` });
}

async function expectAccessible(page: Page) {
  // The accent button's contrast is the design kit's open gap (e2e/a11y-known.json), as in purchase-split.spec.ts.
  const results = await new AxeBuilder({ page }).include('[role="dialog"]').withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa", "wcag22aa"]).disableRules(["color-contrast"]).analyze();
  expect(results.violations.map((violation) => `${violation.id}: ${violation.nodes.map((node) => node.target.join(" ")).join(", ")}`)).toEqual([]);
}

test("the Split row opens the Split view; Just me writes the personal split to the entry", async ({ page, context }, info) => {
  const server = await mockApi(context);
  const form = await openAdd(page);
  await form.getByLabel("Amount (CAD)").fill("54.18");
  await form.getByLabel("Title").fill("Metro");
  const row = form.getByRole("button", { name: /^Split/ });
  await expect(row).toContainText("Just me");

  await row.click();
  const split = splitView(page);
  const addTo = split.getByRole("group", { name: "Add to" });
  await expect(addTo.getByRole("radio", { name: "Just me Only in your spending" })).toBeChecked();
  await expect(addTo.getByRole("radio", { name: "Apartment Household · You and Jo · CAD" })).toBeAttached();
  await expect(addTo.getByRole("radio", { name: "Lisbon Shared trip · Nov 12–19 · 4 people · EUR" })).toBeAttached();
  await expect(split.getByText("Metro · $54.18")).toBeVisible();
  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Equally" }).check({ force: true });
  await split.getByRole("button", { name: "More people" }).click();
  await expect(split.getByRole("status").filter({ hasText: "Your share" })).toContainText("$18.06");
  await expect(split.getByText("Split 3 ways with people outside Penny.")).toBeVisible();
  await expectAccessible(page);
  await capture(page, "personal", info.project.name);
  // The page fits the window: nothing scrolls sideways at any width.
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);

  await split.getByRole("button", { name: "Done" }).click();
  await expect(split).toBeHidden();
  await expect(row).toContainText("$18.06 yours");
  await expect(row).toBeFocused();

  await page.getByRole("dialog", { name: "New entry" }).getByRole("button", { name: SAVE }).click();
  await expect(page.getByText("Expense added")).toBeVisible();
  await expect.poll(() => server.ledger.transactions.find((entry) => entry["title"] === "Metro")).toMatchObject({ total: 5418, share: 1806, participants: 3 });
  expect(server.posted).toEqual([]);
});

test("a household in another currency takes who paid and the shares, which add up to its total", async ({ page, context }, info) => {
  const server = await mockApi(context);
  const form = await openAdd(page);
  await form.getByLabel("Amount (CAD)").fill("54.18");
  await form.getByLabel("Title").fill("Metro");

  // The Household row opens the same view as the Split row.
  await openExtras(form);
  await form.getByRole("button", { name: /^Household/ }).click();
  const split = splitView(page);
  await split.getByRole("radio", { name: /^Lisbon/ }).check({ force: true });
  await expect(split.getByRole("list", { name: "Shares" }).getByRole("listitem")).toHaveCount(4);
  await split.getByLabel("Paid by").selectOption("jo");
  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Amounts" }).check({ force: true });
  // Typed in the currency paid: 24.18 + 10 + 10 + 10 of $54.18.
  await split.getByLabel("Your share in CAD").fill("20");
  for (const name of ["Jo", "Mira", "Sam"]) await split.getByLabel(`${name}'s share in CAD`).fill("10.00");
  await expect(split.getByText("$4.18 left to assign. The shares have to add up to $54.18.")).toBeVisible();
  await expect(split.getByRole("button", { name: "Done" })).toBeDisabled();
  await split.getByLabel("Your share in CAD").fill("24.18");
  await expect(split.getByText(/In Lisbon's balances it counts as €37\.08/)).toBeVisible();
  await expectAccessible(page);
  await capture(page, "shares", info.project.name);
  expect(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth)).toBe(true);
  await split.getByRole("button", { name: "Done" }).click();

  // The shared form: the amount as paid, Jo as the payer, the shares in the trip's euros.
  const shared = page.getByRole("dialog", { name: "New expense" });
  await expect(shared.getByLabel("Amount (CAD)")).toHaveValue("54.18");
  await expect(shared.getByLabel("Title")).toHaveValue("Metro");
  await expect(shared.getByRole("group", { name: "Paid by" }).getByRole("radio", { name: /Jo Silva/ })).toBeChecked();
  await expect(shared.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Amounts" })).toBeChecked();
  await expect(shared.getByText("Adds up to €37.08.")).toBeVisible();
  await expect(shared.getByRole("button", { name: /^Household/ })).toContainText("Lisbon");

  await shared.getByRole("button", { name: SAVE }).click();
  await expect(page.getByText("Metro added")).toBeVisible();
  expect(server.posted).toHaveLength(1);
  const body = server.posted[0]?.body as { totalCents: number; allocations: { userId: string; amountCents: number }[] };
  expect(server.posted[0]?.householdId).toBe("lisbon");
  expect(body).toMatchObject({ title: "Metro", payerUserId: "jo", splitMode: "exact", totalCents: 3708, originalAmount: 5418, originalCurrency: "CAD", rate: "0.684369" });
  expect(body.allocations.reduce((sum, item) => sum + item.amountCents, 0)).toBe(3708);
  expect(body.allocations.find((item) => item.userId === "you")?.amountCents).toBe(1655);
});

test("with no amount, only a split that needs no total can be confirmed; the shared form goes back to Just me", async ({ page, context }) => {
  await mockApi(context);
  const form = await openAdd(page);
  await form.getByRole("button", { name: /^Split/ }).click();
  let split = splitView(page);
  const done = () => splitView(page).getByRole("button", { name: "Done" });

  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Percent" }).check({ force: true });
  await expect(done()).toBeDisabled();
  await expect(split.getByText("Enter the amount first. Without it, only All mine or a number of people can be set.")).toBeVisible();
  await split.getByRole("radio", { name: /^Apartment/ }).check({ force: true });
  await expect(split.getByRole("list", { name: "Shares" }).getByRole("listitem")).toHaveCount(2);
  await expect(done()).toBeEnabled();
  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Amounts" }).check({ force: true });
  await expect(done()).toBeDisabled();
  await expect(split.getByText("Enter the amount first. Without it, only an equal split can be set.")).toBeVisible();
  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Equally" }).check({ force: true });
  await done().click();

  const shared = page.getByRole("dialog", { name: "New expense" });
  await shared.getByLabel("Amount (CAD)").fill("30");
  await shared.getByLabel("Title").fill("Lunch");
  await shared.getByRole("button", { name: /^Household/ }).click();
  split = splitView(page);
  await expect(split.getByRole("radio", { name: /^Apartment/ })).toBeChecked();
  await split.getByRole("radio", { name: /^Just me/ }).check({ force: true });
  await split.getByRole("group", { name: "Split" }).getByRole("radio", { name: "Equally" }).check({ force: true });
  await done().click();

  const personal = page.getByRole("dialog", { name: "New entry" });
  await expect(personal.getByLabel("Amount (CAD)")).toHaveValue("30");
  await expect(personal.getByLabel("Title")).toHaveValue("Lunch");
  await expect(personal.getByRole("button", { name: /^Split/ })).toContainText("$15.00 yours");
});
