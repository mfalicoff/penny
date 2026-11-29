import type { BrowserContext, Page } from "@playwright/test";
import { expect, motionOff, test } from "./test";

// Recurring rules in another currency (MAZ-151, contract 2.8.0) in a real browser, with the sample
// of the recurring-currencies cards: Max's home currency is CAD, Music is US$10.99 a month on Visa,
// and today's rate is 1 USD = 1.3742 CAD, so US$10.99 is about $15.10. The schedule form picks the
// currency beside the amount, shows the amount at today's rate and how each entry gets its own
// rate; Recurring leads with the schedule's own amount. /api is mocked; synthetic data only.
//
// PENNY_MAZ151_CAPTURES=<dir> also writes the cards' screens (light and dark) to <dir> for the
// design review (docs/design/visual-acceptance.md); without it those captures are skipped.

const EMAIL = "max@example.test";
const NOV_9 = new Date("2026-11-09T12:00:00");

const rule = (id: string, title: string, categoryId: string, total: number, nextDate: string, extra: Record<string, unknown> = {}) => ({
  id, title, kind: "expense", total, share: total, categoryId, date: "2026-03-01", note: "", frequency: "monthly", nextDate, anchorDay: Number(nextDate.slice(8)), active: true, ...extra,
});

/** The cards' Recurring: Payday, Rent, Gym, Music in US dollars, paused Magazine, shared Streaming and the TFSA. */
/** Entries paid in US dollars, euros and yen, so the currency menu lists them under Recent, as drawn. */
const paidAbroad = [
  { code: "JPY", amount: 120000, rate: "0.008953", date: "2026-10-02" },
  { code: "EUR", amount: 8500, rate: "1.4612", date: "2026-10-20" },
  { code: "USD", amount: 3499, rate: "1.3738", date: "2026-11-03" },
].map(({ code, amount, rate, date }) => {
  const home = Math.round((amount * Number(rate) * 100) / (code === "JPY" ? 1 : 100));
  return { id: `abroad-${code}`, title: `Paid in ${code}`, kind: "expense", total: home, share: home, categoryId: "fun", date, note: "", originalAmount: amount, originalCurrency: code, rate, rateStatus: "published", rateDate: date };
});

function cardLedger(withMusic: boolean, abroad = true) {
  return {
    version: 4,
    currency: "CAD",
    accounts: [{ id: "chq", name: "Main chequing", type: "bank" }, { id: "visa", name: "Visa", type: "credit" }],
    trips: [],
    categories: [
      { id: "home", name: "Home", icon: "home-outline", color: "#C6953A", kind: "expense" },
      { id: "health", name: "Health", icon: "heart-outline", color: "#3E8E9E", kind: "expense" },
      { id: "fun", name: "Fun", icon: "musical-notes-outline", color: "#C77DBA", kind: "expense" },
      { id: "salary", name: "Salary", icon: "briefcase-outline", color: "#6C9C79", kind: "income" },
      { id: "investments", name: "Investments", icon: "trending-up-outline", color: "#678DB1", kind: "investment" },
    ],
    transactions: abroad ? paidAbroad : [],
    recurring: [
      rule("payday", "Payday", "salary", 320000, "2026-11-28", { kind: "income", accountId: "chq" }),
      rule("rent", "Rent", "home", 145000, "2026-12-01", { accountId: "chq" }),
      rule("gym", "Gym", "health", 4500, "2026-11-18", { accountId: "visa" }),
      ...(withMusic ? [rule("music", "Music", "fun", 1510, "2026-11-24", { accountId: "visa", originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" })] : []),
      rule("magazine", "Magazine", "fun", 1200, "2026-12-05", { accountId: "visa", active: false }),
      rule("tfsa", "TFSA contribution", "investments", 20000, "2026-12-01", { kind: "investment", accountId: "chq" }),
    ],
  };
}

interface Server {
  revision: number;
  ledger: ReturnType<typeof cardLedger>;
}

async function mockApi(context: BrowserContext, ledger: ReturnType<typeof cardLedger>, ratesOn = true): Promise<Server> {
  const server: Server = { revision: 3, ledger };
  const joinedAt = Date.UTC(2026, 0, 5, 12);
  const household = { id: "apt", name: "Apartment", currency: "CAD", creatorId: "u-max", createdAt: joinedAt, memberCount: 2 };
  const shared: Record<string, unknown> = {
    "/api/households": { households: [household] },
    "/api/households/apt": {
      household,
      members: [
        { userId: "u-max", email: EMAIL, joinedAt, joinedOn: "2026-01-05" },
        { userId: "u-sam", email: "sam@example.test", joinedAt, joinedOn: "2026-01-05" },
      ],
    },
    "/api/households/apt/recurring": {
      rules: [{ id: "s1", householdId: "apt", title: "Streaming", totalCents: 1600, payerUserId: "u-sam", splitMode: "equal", category: { name: "Fun", icon: "musical-notes-outline", color: "#C77DBA" }, note: "", nextDate: "2026-11-22", frequency: "monthly", anchorDay: 22, active: true, revision: 1 }],
    },
  };
  await context.route("**/api/**", async (route) => {
    const request = route.request();
    const url = new URL(request.url());
    const path = url.pathname;
    if (path === "/api/info") return route.fulfill({ json: { name: "penny", version: "2.8.0-e2e" } });
    if (path === "/api/auth/me") return route.fulfill({ json: { email: EMAIL } });
    if (path === "/api/auth/oidc") return route.fulfill({ json: { enabled: false, providers: [] } });
    if (path === "/api/receipt-email") return route.fulfill({ json: { enabled: false, domain: null, address: null } });
    if (path === "/api/rates") {
      const date = url.searchParams.get("date") ?? "2026-11-09";
      return route.fulfill({
        json: ratesOn
          ? { enabled: true, source: "European Central Bank", base: "CAD", date, rateDate: "2026-11-06", provisional: date > "2026-11-06", latestDate: "2026-11-06", rates: { USD: "1.3742", EUR: "1.463" } }
          : { enabled: false, source: null, base: "CAD", date, rateDate: null, provisional: false, latestDate: null, rates: {} },
      });
    }
    if (path in shared) return route.fulfill({ json: shared[path] });
    if (path === "/api/v1/search/transactions") return route.fulfill({ json: { version: 1, items: [], totalCount: 0, nextCursor: null } });
    if (path === "/api/ledger") {
      if (request.method() === "PUT") {
        const body = request.postDataJSON() as { revision: number; ledger: Server["ledger"] };
        if (body.revision !== server.revision) return route.fulfill({ status: 409, json: { error: "The ledger changed." } });
        server.revision += 1;
        server.ledger = body.ledger;
      }
      return route.fulfill({ json: { revision: server.revision, ledger: server.ledger } });
    }
    return route.fulfill({ status: 404, json: { error: "API route not found." } });
  });
  return server;
}

async function open(page: Page, path: string) {
  await page.clock.setFixedTime(NOV_9);
  await page.goto(path);
  await expect(page.getByRole("heading", { level: 1 })).toBeVisible();
}

/** The card's form: Music, US$10.99, first on Nov 24, Fun on Visa. */
async function fillMusic(page: Page) {
  await page.getByRole("button", { name: "New schedule" }).first().click();
  const dialog = page.getByRole("dialog", { name: "New schedule" });
  await dialog.getByRole("button", { name: /^Currency: CAD/ }).click();
  await dialog.getByRole("searchbox", { name: "Search currencies" }).fill("USD");
  await dialog.getByRole("searchbox", { name: "Search currencies" }).press("Enter");
  await dialog.getByLabel("Amount (USD)").fill("10.99");
  await dialog.getByLabel("Name").fill("Music");
  await dialog.getByLabel("First date").fill("2026-11-24");
  await dialog.getByLabel("Category").selectOption("fun");
  await dialog.getByLabel("Account").selectOption("visa");
  return dialog;
}

test("a schedule in US dollars saves at today's rate and leads with its own amount on Recurring", async ({ context, page }) => {
  const server = await mockApi(context, cardLedger(false));
  await open(page, "/recurring");
  const dialog = await fillMusic(page);
  await expect(dialog.getByText("≈ $15.10 CAD at today's rate")).toBeVisible();
  await expect(dialog.getByText("On each entry's date")).toBeVisible();
  await expect(dialog.getByText(/Each entry converts to CAD at the European Central Bank rate for its own date/)).toBeVisible();
  await dialog.getByRole("button", { name: "Add schedule" }).click();
  await expect(page.getByText("Music added")).toBeVisible();
  await expect.poll(() => server.ledger.recurring.find((item) => item.title === "Music")).toMatchObject({ total: 1510, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" });
  const row = page.getByRole("button", { name: /^Music/ });
  await expect(row).toContainText("−US$10.99");
  await expect(row).toContainText("≈ $15.10 today");
  await expect(page.getByText(/A schedule in another currency converts each entry to CAD at its date's rate\./)).toBeVisible();
});

test("with rates off, a schedule in another currency uses the last rate, and asks for one when there's none", async ({ context, page }) => {
  await mockApi(context, cardLedger(false, false), false);
  await open(page, "/recurring");
  const dialog = await fillMusic(page);
  await expect(dialog.getByText("Enter a rate to convert")).toBeVisible();
  await dialog.getByRole("button", { name: "Add schedule" }).click();
  await expect(dialog.getByRole("textbox", { name: "Exchange rate: CAD for 1 USD" })).toHaveAttribute("aria-invalid", "true");
  await dialog.getByRole("textbox", { name: "Exchange rate: CAD for 1 USD" }).fill("1.35");
  await expect(dialog.getByText("≈ $14.84 CAD")).toBeVisible();
  await dialog.getByRole("button", { name: "Add schedule" }).click();
  await expect(page.getByText("Music added")).toBeVisible();
});

// ---------- card captures for the design review (PENNY_MAZ151_CAPTURES) ----------

const captures = process.env.PENNY_MAZ151_CAPTURES;

async function capture(page: Page, name: string, scheme: "light" | "dark") {
  await page.waitForTimeout(800);
  await motionOff(page);
  await page.mouse.move(1, 1);
  await page.screenshot({ path: `${captures ?? ""}/${name}.${scheme}.png` });
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(`recurring currency card captures (${scheme})`, () => {
    test.skip(!captures, "Set PENNY_MAZ151_CAPTURES to a directory to capture the cards.");
    test.use({ colorScheme: scheme });

    test("web cards", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "The web cards are drawn at 1440px.");
      await page.setViewportSize({ width: 1440, height: 900 });
      await mockApi(context, cardLedger(true));
      await open(page, "/recurring");
      await expect(page.getByRole("button", { name: /^Music/ })).toContainText("≈ $15.10 today");
      await page.getByRole("button", { name: /^Music/ }).hover();
      await capture(page, "web-recurring-currencies", scheme);
    });

    test("web schedule form", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "The web cards are drawn at 1440px.");
      await page.setViewportSize({ width: 1440, height: 900 });
      await mockApi(context, cardLedger(false));
      await open(page, "/recurring");
      const dialog = await fillMusic(page);
      await expect(dialog.getByText("≈ $15.10 CAD at today's rate")).toBeVisible();
      // The card draws the currency menu open.
      await dialog.getByRole("button", { name: /^Currency: USD/ }).click();
      await capture(page, "web-schedule-form-currency", scheme);
    });

    test("web schedule form in the home currency (web-schedule-form)", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "The web cards are drawn at 1440px.");
      await page.setViewportSize({ width: 1440, height: 900 });
      await mockApi(context, cardLedger(false));
      await open(page, "/recurring");
      await page.getByRole("button", { name: "New schedule" }).first().click();
      const dialog = page.getByRole("dialog", { name: "New schedule" });
      await dialog.getByLabel("Amount (CAD)").fill("75.00");
      await dialog.getByLabel("Name").fill("Internet");
      await dialog.getByLabel("First date").fill("2026-11-18");
      await dialog.getByLabel("Category").selectOption("home");
      await dialog.getByLabel("Account").selectOption("chq");
      await dialog.getByLabel("Amount (CAD)").focus();
      await capture(page, "web-schedule-form", scheme);
    });

    test("iPhone cards at phone width", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "Captured once, at 402px.");
      await page.setViewportSize({ width: 402, height: 874 });
      await mockApi(context, cardLedger(true));
      await open(page, "/recurring");
      await expect(page.getByRole("button", { name: /^Music/ })).toContainText("≈ $15.10 today");
      await capture(page, "iphone-recurring-currencies", scheme);
      await context.unrouteAll({ behavior: "ignoreErrors" });
      await mockApi(context, cardLedger(false));
      await open(page, "/recurring");
      const dialog = await fillMusic(page);
      await expect(dialog.getByText("≈ $15.10 CAD at today's rate")).toBeVisible();
      await capture(page, "iphone-schedule-form-currency", scheme);
    });
  });
}
