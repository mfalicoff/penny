import AxeBuilder from "@axe-core/playwright";
import type { BrowserContext, Page } from "@playwright/test";
import { readFileSync } from "node:fs";
import { expect, motionOff, motionSettled, test } from "./test";

// The household and trip receipt (MAZ-296) on the production build: Print receipt in the
// household's and the trip's top bar, the receipt dialog (the paper, Receipt and Subtotals, the
// month, the Subtotals page checkbox, Print, Download PDF, image, Copy image and Download for
// Excel), an empty month, the whole trip, and the print-friendly view. /api is mocked with the
// receipt cards' sample: Apartment (Max, Mira, Jo; CAD) in November 2026, 14 expenses for
// $3,926.15, and the whole Lisbon trip (Max, Sam, Mira, Jo; CAD, paid partly in euros), 9
// expenses for $1,737.68, printed on Sun Nov 29, 2026 at 9:41 PM. Synthetic data only.
//
// PENNY_MAZ296_CAPTURES=<dir> also writes the cards' screens (light and dark) to <dir> for the
// design review (docs/design/visual-acceptance.md); without it those captures are skipped.

const EMAIL = "max@example.test";
// Sun Nov 29, 2026, 9:41 PM in Toronto.
const NOW = Date.parse("2026-11-30T02:41:00Z");

test.use({ timezoneId: "America/Toronto", locale: "en-CA" });

const member = (userId: string, name: string) => ({ userId, email: `${userId}@example.test`, joinedAt: Date.parse("2026-03-02T12:00:00Z"), joinedOn: "2026-03-02", displayName: name, currency: "CAD" });
const MAX = { ...member("max", "Max Falicoff"), email: EMAIL };
const MIRA = member("mira", "Mira Ito");
const JO = member("jo", "Jo Silva");
const SAM = member("sam", "Sam Kim");
const APARTMENT = { id: "apartment", name: "Apartment", currency: "CAD", creatorId: "max", createdAt: Date.parse("2026-03-02T12:00:00Z"), memberCount: 3 };
const LISBON = { id: "lisbon", name: "Lisbon", currency: "CAD", creatorId: "max", createdAt: Date.parse("2026-09-20T12:00:00Z"), memberCount: 4, trip: { startDate: "2026-11-12", endDate: "2026-11-19" } };
const DETAILS: Record<string, unknown> = {
  apartment: { household: APARTMENT, members: [MAX, MIRA, JO] },
  lisbon: { household: LISBON, members: [MAX, SAM, MIRA, JO] },
};

const CATEGORY = {
  home: { name: "Home", icon: "home-outline", color: "#4F86E8" },
  groceries: { name: "Groceries", icon: "basket-outline", color: "#3A9E8F" },
  food: { name: "Food & drinks", icon: "cafe-outline", color: "#E47850" },
  transport: { name: "Transport", icon: "airplane-outline", color: "#678DB1" },
  stay: { name: "Stay", icon: "bed-outline", color: "#C6953A" },
  fun: { name: "Fun", icon: "musical-notes-outline", color: "#7C9A3C" },
  health: { name: "Health", icon: "medkit-outline", color: "#C8798D" },
};

/** Equal shares, members by id, the remainder a cent each to the first ids (as the server splits). */
function equal(total: number, ids: string[]) {
  const sorted = [...ids].sort();
  const each = Math.floor(total / sorted.length);
  return sorted.map((userId, index) => ({ userId, amountCents: each + (index < total % sorted.length ? 1 : 0) }));
}

let next = 0;
function expense(householdId: string, date: string, title: string, totalCents: number, payerUserId: string, category: keyof typeof CATEGORY, ids: string[], extra: Record<string, unknown> = {}) {
  next += 1;
  return {
    id: `${householdId}-${String(next)}`,
    householdId,
    title,
    date,
    totalCents,
    payerUserId,
    splitMode: "equal",
    category: CATEGORY[category],
    note: "A note the receipt never prints",
    splits: equal(totalCents, ids),
    revision: 1,
    createdBy: payerUserId,
    createdAt: NOW,
    updatedBy: payerUserId,
    updatedAt: NOW,
    payments: [],
    paymentsClosed: false,
    ...extra,
  };
}

const HOME = ["max", "mira", "jo"];
const NOVEMBER = [
  expense("apartment", "2026-11-01", "Rent", 290000, "max", "home", HOME, { splitMode: "percent", splits: [{ userId: "jo", amountCents: 72500 }, { userId: "max", amountCents: 145000 }, { userId: "mira", amountCents: 72500 }] }),
  expense("apartment", "2026-11-02", "Internet", 6510, "mira", "home", HOME),
  expense("apartment", "2026-11-03", "Costco run", 18420, "jo", "groceries", HOME),
  expense("apartment", "2026-11-04", "Hydro", 9630, "mira", "home", HOME),
  expense("apartment", "2026-11-06", "Cleaning supplies", 4170, "mira", "home", HOME),
  expense("apartment", "2026-11-08", "Pizza night", 5460, "max", "food", HOME),
  expense("apartment", "2026-11-10", "Amazon.com", 4200, "jo", "home", HOME, { originalAmount: 2999, originalCurrency: "USD", rate: "1.4004", rateStatus: "published", rateDate: "2026-11-10" }),
  expense("apartment", "2026-11-12", "Metro", 13245, "max", "groceries", HOME),
  expense("apartment", "2026-11-15", "Hardware store", 3840, "jo", "home", HOME),
  expense("apartment", "2026-11-18", "Gas bill", 7290, "mira", "home", HOME),
  expense("apartment", "2026-11-21", "IGA", 11820, "jo", "groceries", HOME),
  expense("apartment", "2026-11-24", "Plants", 4770, "max", "home", HOME),
  expense("apartment", "2026-11-26", "Housewarming wine", 3600, "mira", "food", HOME),
  expense("apartment", "2026-11-28", "Metro", 9660, "max", "groceries", HOME),
];
const OCTOBER = [expense("apartment", "2026-10-01", "Rent", 290000, "max", "home", HOME)];
const TRIP = ["max", "sam", "mira", "jo"];
const eur = (originalAmount: number, rate: string, date: string) => ({ originalAmount, originalCurrency: "EUR", rate, rateStatus: "published", rateDate: date });
const LISBON_EXPENSES = [
  expense("lisbon", "2026-10-02", "Flights", 82400, "sam", "transport", TRIP),
  expense("lisbon", "2026-10-08", "Apartment in Alfama", 36800, "max", "stay", TRIP),
  expense("lisbon", "2026-11-03", "Travel insurance", 2240, "mira", "health", TRIP),
  expense("lisbon", "2026-11-13", "Pastéis de Belém", 2816, "jo", "food", TRIP, eur(1840, "1.5304", "2026-11-13")),
  expense("lisbon", "2026-11-14", "Tram 28 day passes", 4224, "mira", "transport", TRIP, eur(2760, "1.5304", "2026-11-13")),
  expense("lisbon", "2026-11-15", "Dinner in Bairro Alto", 21728, "max", "food", TRIP, eur(14200, "1.53015", "2026-11-13")),
  expense("lisbon", "2026-11-16", "Sintra train", 2940, "sam", "transport", TRIP, eur(1920, "1.5313", "2026-11-16")),
  expense("lisbon", "2026-11-17", "Fado night", 14688, "jo", "fun", TRIP, eur(9600, "1.53", "2026-11-16")),
  expense("lisbon", "2026-11-18", "Pingo Doce", 5932, "mira", "groceries", TRIP, eur(3877, "1.53", "2026-11-18")),
];

const LEDGER = {
  version: 4,
  currency: "CAD",
  accounts: [{ id: "chq", name: "Chequing", type: "bank" }],
  trips: [],
  categories: [{ id: "home", name: "Home", icon: "home-outline", color: "#4F86E8", kind: "expense" }],
  transactions: [],
  recurring: [],
};

async function mockApi(context: BrowserContext) {
  await context.route("**/api/**", async (route) => {
    const url = new URL(route.request().url());
    const path = url.pathname;
    if (path === "/api/info") return route.fulfill({ json: { name: "penny", version: "2.7.0-e2e" } });
    if (path === "/api/auth/me") return route.fulfill({ json: { email: EMAIL, userId: "max", displayName: "Max Falicoff" } });
    if (path === "/api/auth/oidc") return route.fulfill({ json: { enabled: false, providers: [] } });
    if (path === "/api/receipt-email") return route.fulfill({ json: { enabled: false, domain: null, address: null } });
    if (path === "/api/receipt-inbox" || path === "/api/purchase-inbox") return route.fulfill({ json: { items: [], next: null } });
    if (path === "/api/ledger") return route.fulfill({ json: { revision: 1, ledger: LEDGER } });
    if (path === "/api/rates") return route.fulfill({ json: { enabled: false } });
    if (path === "/api/households") return route.fulfill({ json: { households: [APARTMENT, LISBON] } });
    if (path === "/api/households/projection") return route.fulfill({ json: { transactions: [], scheduled: [] } });
    if (path === "/api/v1/search/transactions") return route.fulfill({ json: { version: 1, items: [], totalCount: 0, nextCursor: null } });
    const household = /^\/api\/households\/(apartment|lisbon)(\/.*)?$/.exec(path);
    if (household) {
      const [, hid = "", rest = ""] = household;
      if (rest === "") return route.fulfill({ json: DETAILS[hid] });
      if (rest === "/expenses") return route.fulfill({ json: { expenses: hid === "lisbon" ? LISBON_EXPENSES : [...OCTOBER, ...NOVEMBER] } });
      if (rest.startsWith("/months/")) {
        const month = rest.slice("/months/".length);
        const expenses = month === "2026-11" ? NOVEMBER : month === "2026-10" ? OCTOBER : [];
        return route.fulfill({ json: { month, expenses, reimbursements: [], balances: [], suggestions: [], overdue: false, overdueMonths: [] } });
      }
      if (rest === "/trip-settlement") return route.fulfill({ json: { reimbursements: [], balances: [], suggestions: [], overdue: false } });
      if (rest === "/recurring") return route.fulfill({ json: { rules: [] } });
      if (rest.startsWith("/audit")) return route.fulfill({ json: { events: [] } });
      if (rest === "/email-invites") return route.fulfill({ json: { items: [] } });
    }
    return route.fulfill({ status: 404, json: { error: "API route not found." } });
  });
}

/** Print receipt: in the top bar, or in the … menu on phones. */
async function printReceipt(page: Page, where: "household" | "trip") {
  await expect(page.getByRole("button", { name: /^(Print receipt|Household actions|Trip actions)$/ }).first()).toBeVisible();
  const button = page.getByRole("button", { name: "Print receipt" });
  if (await button.isVisible()) {
    await button.click();
    return;
  }
  const menu = where === "household" ? "Household actions" : "Trip actions";
  await page.getByRole("button", { name: menu }).click();
  await page.getByRole("list", { name: menu }).getByRole("button", { name: "Print receipt" }).click();
}

async function openReceipt(page: Page, where: "household" | "trip") {
  await page.clock.setFixedTime(NOW);
  await page.goto(where === "household" ? "/households/apartment" : "/trips/lisbon");
  await expect(page.getByRole("heading", { level: 1, name: where === "household" ? "Apartment" : "Lisbon" })).toBeVisible();
  await printReceipt(page, where);
  const dialog = page.getByRole("dialog", { name: where === "household" ? "Receipt Apartment" : "Receipt Lisbon" });
  await expect(dialog.getByRole("document", { name: /^Receipt for/ })).toBeVisible();
  return dialog;
}

test.describe("household and trip receipt", () => {
  test.beforeEach(async ({ context, page }) => {
    await motionOff(page);
    await mockApi(context);
  });

  test("prints a household's month with each member's share and Settle up, and steps months", async ({ page }) => {
    const dialog = await openReceipt(page, "household");
    const paper = dialog.getByRole("document", { name: "Receipt for Apartment" });
    await expect(paper).toContainText("HOUSEHOLD RECEIPT");
    await expect(paper).toContainText("NOVEMBER 1–30, 2026");
    await expect(paper).toContainText("SUN 29 NOV 2026");
    await expect(paper).toContainText("9:41 PM");
    await expect(paper).toContainText("Max · Mira · Jo");
    await expect(paper).toContainText("14 ITEMS");
    await expect(paper).toContainText("$3,926.15");
    await expect(paper).toContainText("US$29.99 · Jo paid");
    await expect(paper).toContainText("Max paid · by percent");
    await expect(paper).toContainText("SETTLE UP · NOV 30");
    await expect(paper.locator(".rp-kv", { hasText: "Mira pays Max" })).toContainText("755.05");
    await expect(paper.locator(".rp-kv", { hasText: "Jo pays Max" })).toContainText("684.25");
    // Notes never print.
    await expect(paper).not.toContainText("A note the receipt never prints");

    await dialog.getByRole("button", { name: "Subtotals" }).click();
    const subtotals = dialog.getByRole("document", { name: "Subtotals for Apartment" });
    await expect(subtotals).toContainText("BY CATEGORY");
    await expect(subtotals.locator(".rp-bars__row", { hasText: "Home" })).toContainText("3,304.10");
    await expect(subtotals.getByRole("row", { name: /Max/ })).toContainText("+1,439.30");

    await dialog.getByRole("button", { name: "Previous month" }).click();
    await expect(dialog.getByRole("combobox", { name: "Month" })).toHaveValue("2026-10");
    await expect(dialog.getByRole("document", { name: "Subtotals for Apartment" })).toContainText("OCTOBER 1–31, 2026");
    await expect(dialog.getByRole("button", { name: "Next month" })).toBeEnabled();
    await dialog.getByRole("button", { name: "Next month" }).click();
    await expect(dialog.getByRole("button", { name: "Next month" })).toBeDisabled();
    // Every month since the household started, newest first.
    const options = dialog.getByRole("combobox", { name: "Month" }).locator("option");
    await expect(options.first()).toHaveText("November 2026 (this month)");
    await expect(options.last()).toHaveText("March 2026");
  });

  test("an empty month prints an empty receipt and turns the actions off", async ({ page }) => {
    const dialog = await openReceipt(page, "household");
    await dialog.getByRole("combobox", { name: "Month" }).selectOption("2026-06");
    const paper = dialog.getByRole("document", { name: "Receipt for Apartment" });
    await expect(paper).toContainText("NO SHARED EXPENSES");
    await expect(paper).toContainText("in June 2026");
    await expect(paper).toContainText("0 ITEMS");
    await expect(paper).toContainText("$0.00");
    await expect(paper).toContainText("Nothing to settle");
    await expect(dialog.getByText("No shared expenses in June")).toBeVisible();
    for (const name of ["Subtotals", /^Print/, /^Download PDF/, /^Download image/, "Copy image", /^Download for Excel/]) {
      await expect(dialog.getByRole("button", { name })).toBeDisabled();
    }
    await expect(dialog.getByRole("checkbox", { name: /Add the Subtotals page/ })).toBeDisabled();
  });

  test("downloads the CSV, the PDF and the image", async ({ page }) => {
    const dialog = await openReceipt(page, "household");
    const csv = page.waitForEvent("download");
    await dialog.getByRole("button", { name: /^Download for Excel/ }).click();
    const file = await csv;
    expect(file.suggestedFilename()).toBe("apartment-2026-11.csv");
    const text = readFileSync(await file.path(), "utf8");
    expect(text.startsWith("﻿Date,Title,Category,Paid by,Amount,Currency,Original amount,Original currency,Exchange rate,Max share,Mira share,Jo share\r\n")).toBe(true);
    expect(text).toContain("2026-11-10,Amazon.com,Home,Jo,42.00,CAD,29.99,USD,1.4004,14.00,14.00,14.00\r\n");
    expect(text).not.toContain("A note the receipt never prints");

    await dialog.getByRole("checkbox", { name: /Add the Subtotals page/ }).check();
    const pdf = page.waitForEvent("download");
    await dialog.getByRole("button", { name: /^Download PDF/ }).click();
    const pdfFile = await pdf;
    expect(pdfFile.suggestedFilename()).toBe("apartment-2026-11.pdf");
    const bytes = readFileSync(await pdfFile.path());
    expect(bytes.subarray(0, 8).toString("latin1")).toBe("%PDF-1.4");
    expect(bytes.toString("latin1")).toContain("/Count 2");

    const png = page.waitForEvent("download");
    await dialog.getByRole("button", { name: /^Download image/ }).click();
    const image = await png;
    expect(image.suggestedFilename()).toBe("apartment-2026-11.png");
    expect(readFileSync(await image.path()).subarray(1, 4).toString("latin1")).toBe("PNG");
  });

  test("prints a whole trip with its euros and the whole trip's settle up", async ({ page }) => {
    const dialog = await openReceipt(page, "trip");
    await expect(dialog.getByText("Whole trip · Nov 12–19, 2026")).toBeVisible();
    await expect(dialog.getByRole("combobox", { name: "Month" })).toHaveCount(0);
    const paper = dialog.getByRole("document", { name: "Receipt for Lisbon" });
    await expect(paper).toContainText("TRIP RECEIPT");
    await expect(paper).toContainText("NOV 12–19, 2026 · WHOLE TRIP");
    await expect(paper).toContainText("Max · Sam · Mira · Jo");
    await expect(paper).toContainText("€18.40 · Jo paid");
    await expect(paper).toContainText("9 ITEMS");
    await expect(paper).toContainText("$1,737.68");
    await expect(paper).toContainText("SETTLE UP · WHOLE TRIP");
    await expect(paper.locator(".rp-kv", { hasText: "Mira pays Sam" })).toContainText("310.46");
    await expect(paper.locator(".rp-kv", { hasText: "Jo pays Max" })).toContainText("150.86");
    await expect(paper).toContainText("LIS 2026 11");
  });

  test("the print-friendly view prints the receipt alone, with Subtotals on its own page when added", async ({ page }) => {
    const dialog = await openReceipt(page, "household");
    await dialog.getByRole("checkbox", { name: /Add the Subtotals page/ }).check();
    await page.emulateMedia({ media: "print" });
    const print = page.locator(".receipt-print");
    await expect(print).toBeVisible();
    await expect(print.locator(".receipt-print__slip")).toHaveCount(2);
    await expect(dialog).toBeHidden();
    await expect(print.locator(".receipt-paper").first()).toHaveCSS("background-color", "rgb(255, 255, 255)");
    await page.emulateMedia({ media: "screen" });
    await expect(print).toBeHidden();
  });

  test("the dialog is accessible and fits a 320px phone", async ({ page }) => {
    await page.setViewportSize({ width: 320, height: 720 });
    const dialog = await openReceipt(page, "household");
    await motionSettled(page);
    // The dialog fits the screen and never scrolls sideways.
    const panel = page.locator(".receipt-dialog");
    const box = await panel.boundingBox();
    expect(box && box.x >= 0 && box.x + box.width <= 320).toBe(true);
    expect(await panel.evaluate((element) => element.scrollWidth - element.clientWidth)).toBeLessThanOrEqual(0);
    await expect(dialog.getByRole("button", { name: /^Download for Excel/ })).toBeVisible();
    const results = await new AxeBuilder({ page }).include(".receipt-dialog").analyze();
    expect(results.violations).toEqual([]);
  });

  test("Escape closes the receipt and focus returns to Print receipt", async ({ page, isMobile }) => {
    test.skip(isMobile, "Phones open it from the … menu, which closes.");
    const dialog = await openReceipt(page, "household");
    await page.keyboard.press("Escape");
    await expect(dialog).toBeHidden();
    await expect(page.getByRole("button", { name: "Print receipt" })).toBeFocused();
  });
});

test.describe("receipt motion", () => {
  test("the paper feeds out of the slot, and only fades in with reduced motion", async ({ context, page }) => {
    await mockApi(context);
    await page.clock.setFixedTime(NOW);
    await page.goto("/households/apartment");
    await printReceipt(page, "household");
    const move = page.getByRole("dialog").locator(".receipt-move");
    await expect(move.locator(".receipt-paper")).toBeVisible();
    const feeds = await move.evaluate((element) => element.getAnimations().map((animation) => (animation.effect as KeyframeEffect).getKeyframes().map((frame) => frame["transform"] ?? frame["opacity"])));
    expect(feeds.flat().some((value) => String(value).startsWith("translateY(-"))).toBe(true);
    await page.keyboard.press("Escape");

    await page.emulateMedia({ reducedMotion: "reduce" });
    await printReceipt(page, "household");
    await expect(move.locator(".receipt-paper")).toBeVisible();
    const fades = await move.evaluate((element) => element.getAnimations().map((animation) => (animation.effect as KeyframeEffect).getKeyframes().map((frame) => frame["transform"] ?? frame["opacity"])));
    expect(fades.flat().some((value) => String(value).startsWith("translateY"))).toBe(false);
  });
});

// ---------- card captures for the design review (PENNY_MAZ296_CAPTURES) ----------

const captures = process.env.PENNY_MAZ296_CAPTURES;
const prefix = process.env.PENNY_MAZ296_PREFIX ?? "";

async function capture(page: Page, name: string, scheme: "light" | "dark") {
  await page.waitForTimeout(400);
  await page.mouse.move(1, 1);
  await page.screenshot({ path: `${captures ?? ""}/${prefix}${name}.${scheme}.png` });
}

for (const scheme of ["light", "dark"] as const) {
  test.describe(`receipt card captures (${scheme})`, () => {
    test.skip(!captures, "Set PENNY_MAZ296_CAPTURES to a directory to capture the cards.");
    // The cards' own size: the browser window's content.
    test.use({ colorScheme: scheme, viewport: { width: 1440, height: 860 }, deviceScaleFactor: 2 });

    test("web receipt cards", async ({ context, page, isMobile }) => {
      test.skip(isMobile, "web-* cards are desktop captures.");
      await motionOff(page);
      await mockApi(context);
      await page.clock.setFixedTime(NOW);
      await page.goto("/households/apartment");
      await expect(page.getByRole("button", { name: "Print receipt" })).toBeVisible();
      await capture(page, "web-household-receipt-button", scheme);
      let dialog = await openReceipt(page, "household");
      await dialog.locator(".receipt-view").evaluate((element) => { element.scrollTop = 300; });
      await capture(page, "web-household-receipt", scheme);
      await dialog.getByRole("combobox", { name: "Month" }).selectOption("2026-06");
      await expect(dialog.getByText("No shared expenses in June")).toBeVisible();
      await capture(page, "web-household-receipt-empty", scheme);
      await dialog.getByRole("combobox", { name: "Month" }).selectOption("2026-11");
      await dialog.getByRole("checkbox", { name: /Add the Subtotals page/ }).check();
      // What the browser prints (`web-receipt-print`): the PDF Chromium makes from the print view.
      await page.emulateMedia({ media: "print" });
      await page.pdf({ path: `${captures ?? ""}/${prefix}web-receipt-print.pdf`, format: "Letter" }).catch(() => undefined);
      await page.emulateMedia({ media: "screen" });
      // The shared image and the downloaded PDF, drawn on a canvas in the browser.
      for (const [button, file] of [[/^Download image/, "receipt-image.png"], [/^Download PDF/, "receipt-download.pdf"]] as const) {
        const saved = page.waitForEvent("download");
        await dialog.getByRole("button", { name: button }).click();
        await (await saved).saveAs(`${captures ?? ""}/${prefix}${file.replace(".", `.${scheme}.`)}`);
      }
      await page.keyboard.press("Escape");

      await page.goto("/trips/lisbon");
      await expect(page.getByRole("button", { name: "Print receipt" })).toBeVisible();
      await capture(page, "web-trip-receipt-button", scheme);
      dialog = await openReceipt(page, "trip");
      await dialog.getByRole("button", { name: "Subtotals" }).click();
      await dialog.getByRole("checkbox", { name: /Add the Subtotals page/ }).check();
      await capture(page, "web-trip-receipt", scheme);
    });
  });
}
