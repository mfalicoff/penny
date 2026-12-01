import { configure, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { entry, setOnline } from "./fakes/ledgerServer";
import { inboxItem, inboxServer, localNoon, purchase } from "./fakes/inboxServer";
import { ALEX, json, renderApp } from "./render";

/**
 * Captured purchases in the Inbox (MAZ-291, cards `web-inbox-captured`, `web-capture-*`): the
 * combined count, the list with suggested categories and matches, Add with the card's account
 * and the day's rate, Discard with Undo, Attach to an entry, and Add all. Synthetic data only.
 */

configure({ asyncUtilTimeout: 4000 });
vi.setConfig({ testTimeout: 20_000 });

afterEach(() => {
  setOnline(true);
});

const sidebar = async () => (await screen.findAllByRole("complementary", { name: "Penny" }))[0] as HTMLElement;
const purchaseList = () => screen.findByRole("list", { name: "Purchases to review" });

const ledger = {
  accounts: [
    { id: "chq", name: "Chequing", type: "bank" },
    { id: "visa", name: "Visa", type: "credit" },
  ],
  transactions: [entry("old-steam", "Steam", { categoryId: "food", date: "2026-10-01", total: 2000, share: 2000 })],
};

const rates = () => (url: string) => {
  const date = new URL(url, "https://penny.test").searchParams.get("date") ?? "";
  return json({ enabled: true, source: "European Central Bank", base: "CAD", date, rateDate: date, provisional: false, latestDate: date, rates: { USD: "1.3742" } });
};

describe("the Inbox count", () => {
  it("counts purchases to review and receipts to attach together", async () => {
    inboxServer({ items: [inboxItem(1)], purchases: [purchase(1), purchase(2), purchase(3, { status: "done", outcome: "discarded", resolvedAt: 1 })] });
    renderApp("/");
    const link = await within(await sidebar()).findByRole("link", { name: /^Inbox\W*3\s*to review$/ });
    expect(link).toHaveAttribute("href", "/receipts?status=to_review");
  });

  it("shows the Inbox for purchases alone, with emailed receipts off", async () => {
    inboxServer({ enabled: false, purchases: [purchase(1)] });
    renderApp("/receipts");
    await within(await sidebar()).findByRole("link", { name: /^Inbox\W*1\s*to review$/ });
    expect(await purchaseList()).toHaveTextContent("Shop 1");
    expect(screen.queryByRole("heading", { name: "Emailed receipts" })).not.toBeInTheDocument();
  });
});

describe("the list", () => {
  it("lists purchases first, then emailed receipts, with the suggested category, card and a receipt match", async () => {
    inboxServer({
      ledger,
      items: [inboxItem(1, { from: `"Shop 1" <billing@shop.example>`, receivedAt: localNoon("2026-11-12") + 60_000 })],
      purchases: [purchase(1), purchase(2, { merchant: "Steam", amount: 3499, currency: "USD", card: "Amex 0002", capturedAt: localNoon("2026-11-10") })],
      rates: rates(),
    });
    renderApp("/receipts");
    const list = await purchaseList();
    await screen.findByRole("heading", { name: "Emailed receipts" });
    const headings = screen.getAllByRole("heading", { level: 2 }).map((heading) => heading.textContent);
    expect(headings.indexOf("Purchases")).toBeLessThan(headings.indexOf("Emailed receipts"));
    const rows = within(list).getAllByRole("listitem");
    expect(rows[0]).toHaveTextContent("Shop 1");
    expect(rows[0]).toHaveTextContent("Visa 0001");
    expect(rows[0]).toHaveTextContent("Matches a receipt");
    await waitFor(() => {
      expect(rows[1]).toHaveTextContent("Food & drinks · Amex 0002");
      expect(rows[1]).toHaveTextContent("−$48.08US$34.99");
    });
  });

  it("says there is nothing to review", async () => {
    inboxServer({ purchases: [] });
    renderApp("/receipts");
    expect(await screen.findByRole("heading", { name: "Nothing to review" })).toBeInTheDocument();
    expect(screen.getByRole("link", { name: "Your receipt email address" })).toHaveAttribute("href", "/settings/receipt-email");
  });
});

describe("Add", () => {
  it("adds the purchase with the suggested category, the card's account and the day's rate, then leaves the list", async () => {
    const server = inboxServer({
      ledger,
      purchases: [purchase(2, { merchant: "Steam", amount: 3499, currency: "USD", card: "Visa 0001", capturedAt: localNoon("2026-11-10") })],
      cards: [{ card: "VISA 0001", accountId: "visa" }],
      rates: rates(),
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(await within(await purchaseList()).findByRole("button", { name: /^Steam/ }));
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    expect(within(sheet).getByLabelText("Title")).toHaveValue("Steam");
    expect(within(sheet).getByText("Suggested from your last Steam entry")).toBeInTheDocument();
    expect(within(sheet).getByRole("radio", { name: "Food & drinks" })).toBeChecked();
    await waitFor(() => {
      expect(within(sheet).getByText("From your Visa 0001 card")).toBeInTheDocument();
    });
    expect(await within(sheet).findByText("1 USD = 1.3742 CAD")).toBeInTheDocument();
    await user.click(within(sheet).getByRole("button", { name: /Add expense/ }));
    await waitFor(() => {
      expect(server.inbox.resolutions).toHaveLength(1);
    });
    const added = server.inbox.resolutions[0]?.body as { outcome: string; entryId: string };
    expect(added.outcome).toBe("added");
    await waitFor(() => {
      expect(server.state.ledger.transactions.find((item) => item.id === added.entryId)).toMatchObject({
        title: "Steam",
        total: 4808,
        categoryId: "food",
        accountId: "visa",
        date: "2026-11-10",
        originalAmount: 3499,
        originalCurrency: "USD",
        rate: "1.3742",
      });
    });
    expect(await screen.findByRole("heading", { name: "Nothing to review" })).toBeInTheDocument();
  });

  it("adds it to a household from the Split page, split equally and paid by you", async () => {
    const server = inboxServer({ ledger, purchases: [purchase(1, { merchant: "Metro", amount: 5418 })], shared: { id: "s1", householdId: "h1", title: "x", totalCents: 100, date: "2026-11-01", revision: 1 } });
    const created: unknown[] = [];
    const base = server.fetchMock.getMockImplementation();
    server.fetchMock.mockImplementation((input, init) => {
      if (input === "/api/auth/me") return Promise.resolve(json({ email: ALEX, userId: "u1" }));
      if (input === "/api/households/h1/expenses" && init?.method === "POST") {
        const body = JSON.parse(init.body as string) as { title: string; totalCents: number; category: object; date: string };
        created.push(body);
        const half = body.totalCents / 2;
        return Promise.resolve(
          json(
            {
              expense: {
                id: "new-expense",
                householdId: "h1",
                title: body.title,
                totalCents: body.totalCents,
                payerUserId: "u1",
                splitMode: "equal",
                category: body.category,
                note: "",
                date: body.date,
                splits: [{ userId: "u1", amountCents: Math.ceil(half) }, { userId: "u2", amountCents: Math.floor(half) }],
                revision: 1,
                createdBy: "u1",
                createdAt: 1,
                updatedBy: "u1",
                updatedAt: 1,
                payments: [],
                paymentsClosed: false,
              },
            },
            201,
          ),
        );
      }
      return base ? base(input, init) : Promise.resolve(json({}, 404));
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(await within(await purchaseList()).findByRole("button", { name: /^Metro/ }));
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    await user.click(within(sheet).getByRole("button", { name: /^Split\s*Just me$/ }));
    await waitFor(() => {
      expect(within(sheet).getByRole("option", { name: "Maison · 2 people · CAD" })).toBeInTheDocument();
    });
    await user.selectOptions(within(sheet).getByLabelText("Add to"), "h1");
    expect(await within(sheet).findByText("Sam owes you $27.09. The expense is added to Maison for both of you.")).toBeInTheDocument();
    await user.click(within(sheet).getByRole("button", { name: /Add to Maison/ }));
    await waitFor(() => {
      expect(server.inbox.resolutions[0]?.body).toEqual({ outcome: "added", entryId: "new-expense", householdId: "h1" });
    });
    expect(created[0]).toMatchObject({ title: "Metro", totalCents: 5418, splitMode: "equal", category: { name: "Food & drinks" } });
  });
});

describe("triage", () => {
  it("says where a merged purchase came from, in its row and its sheet (contract 2.9.0)", async () => {
    const at = localNoon("2026-11-12");
    const source = (kind: "wallet" | "wealthsimple", merchant: string, card: string | null, minute: number) => ({
      idempotencyKey: `${kind}-1`,
      source: kind,
      sourceApp: null,
      merchant,
      card,
      capturedAt: at + minute * 60_000,
    });
    inboxServer({
      purchases: [
        purchase(1, { merchant: "Sample Cafe", amount: 1234, card: "Sample Card", sources: [source("wallet", "Sample Cafe", "Sample Card", 0), source("wealthsimple", "SAMPLE CAFE", null, 1)] }),
        purchase(2, { capturedAt: at - 60_000 }),
      ],
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    const rows = within(await purchaseList()).getAllByRole("listitem");
    expect(rows[0]).toHaveTextContent("Wallet · Wealthsimple · Sample Card");
    expect(rows[1]).not.toHaveTextContent("Apple Pay");
    await user.click(await within(await purchaseList()).findByRole("button", { name: /^Sample Cafe/ }));
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    expect(sheet).toHaveTextContent("Wallet · Wealthsimple · Sample Card");
    expect(sheet).toHaveTextContent("Merged from 2 notifications");
  });

  it("discards with Undo", async () => {
    const server = inboxServer({ purchases: [purchase(1)] });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(await within(await purchaseList()).findByRole("button", { name: /^Shop 1/ }));
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    await user.click(within(sheet).getByRole("button", { name: "Discard" }));
    expect(await screen.findByText("Purchase discarded")).toBeInTheDocument();
    expect(server.inbox.resolutions[0]?.body).toEqual({ outcome: "discarded" });
    await user.click(screen.getByRole("button", { name: "Undo" }));
    expect(await purchaseList()).toHaveTextContent("Shop 1");
    expect(server.inbox.purchases?.[0]?.status).toBe("to_review");
  });

  it("attaches to an entry that is the same purchase, adding nothing new", async () => {
    const server = inboxServer({ ledger: { transactions: [entry("coffee", "Coffee", { total: 675, share: 675, date: "2026-11-12" })] }, purchases: [purchase(1, { merchant: "Mill St. Coffee", amount: 675 })] });
    const user = userEvent.setup();
    renderApp("/receipts");
    const list = await purchaseList();
    await waitFor(() => {
      expect(list).toHaveTextContent("Matches an entry");
    });
    const before = server.state.revision;
    await user.click(await within(list).findByRole("button", { name: /^Mill St. Coffee/ }));
    const dialog = await screen.findByRole("dialog", { name: "Mill St. Coffee" });
    expect(within(dialog).getByText("Looks like the same purchase")).toBeInTheDocument();
    await user.click(within(dialog).getByRole("button", { name: "Attach to Coffee" }));
    await waitFor(() => {
      expect(server.inbox.resolutions[0]?.body).toEqual({ outcome: "attached", entryId: "coffee" });
    });
    expect(server.state.revision).toBe(before);
  });

  it("adds all the purchases that match nothing, and keeps the rest", async () => {
    const server = inboxServer({
      ledger: { transactions: [entry("coffee", "Coffee", { total: 675, share: 675, date: "2026-11-12" })] },
      purchases: [purchase(1, { merchant: "Mill St. Coffee", amount: 675 }), purchase(2, { merchant: "Metro", amount: 5418 }), purchase(3, { merchant: "Bakery", amount: 450 })],
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await purchaseList();
    await user.click(await screen.findByRole("button", { name: "Add all" }));
    const dialog = await screen.findByRole("dialog", { name: "Add all purchases" });
    expect(within(dialog).getByText("Stays in the Inbox")).toBeInTheDocument();
    expect(within(dialog).getByText("$58.68")).toBeInTheDocument();
    await user.click(within(dialog).getByRole("button", { name: "Add 2 expenses" }));
    await waitFor(() => {
      expect(server.inbox.resolutions.map((item) => (item.body as { outcome: string }).outcome)).toEqual(["added", "added"]);
    });
    await waitFor(() => {
      expect(server.state.ledger.transactions.map((item) => item.title).sort()).toEqual(["Bakery", "Coffee", "Metro"]);
    });
    expect(await purchaseList()).toHaveTextContent("Mill St. Coffee");
  });
});

describe("Receipt, repeat, trip", () => {
  const withTrip = {
    ...ledger,
    trips: [
      {
        id: "mtl",
        name: "Montréal weekend",
        startDate: "2026-12-04",
        endDate: "2026-12-06",
      },
    ],
  };

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("at phone width replaces the sheet, attaches an emailed receipt, repeats, picks your trip and keeps a note", async () => {
    const server = inboxServer({
      ledger: withTrip,
      purchases: [purchase(1, { merchant: "Metro", amount: 5418 })],
      items: [
        inboxItem(7, { subject: "Your Acme Store receipt for order 4412" }),
      ],
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(
      await within(await purchaseList()).findByRole("button", {
        name: /^Metro/,
      }),
    );
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    expect(within(sheet).queryByLabelText("Trip")).not.toBeInTheDocument();
    await user.click(
      within(sheet).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    );

    const page = await screen.findByRole("dialog", {
      name: "Receipt, repeat, trip",
    });
    expect(within(page).getByText("Metro · $54.18")).toBeInTheDocument();
    expect(
      within(page).getByRole("button", { name: "Back to the purchase" }),
    ).toHaveFocus();
    expect(
      within(page).queryByRole("button", { name: /Add expense/ }),
    ).not.toBeInTheDocument();
    expect(
      await within(page).findByText(
        "From Inbox lists the receipts emailed to your Penny address.",
      ),
    ).toBeInTheDocument();
    await user.click(
      within(page).getByRole("button", {
        name: "Attach a receipt from your inbox",
      }),
    );
    const picker = await screen.findByRole("dialog", {
      name: "Choose a receipt from your inbox",
    });
    await user.click(
      within(picker).getByRole("button", {
        name: "Use invoice-7.pdf from Acme Store",
      }),
    );
    expect(await within(page).findByText("invoice-7.pdf")).toBeInTheDocument();
    await user.click(within(page).getByRole("radio", { name: "Monthly" }));
    expect(
      within(page).getByText(/^Monthly on the 12th\./),
    ).toBeInTheDocument();
    expect(within(page).getByText("Dec 4–6 · just you")).toBeInTheDocument();
    await user.click(
      within(page).getByRole("radio", { name: /Montréal weekend/ }),
    );
    await user.type(within(page).getByLabelText("Note"), "Party supplies");
    await user.click(within(page).getByRole("button", { name: "Done" }));

    const back = await screen.findByRole("dialog", { name: "Purchase" });
    expect(
      within(back).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    ).toHaveTextContent("Receipt · Monthly · Montréal weekend · Note");
    expect(
      within(back).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    ).toHaveFocus();
    await user.click(within(back).getByRole("button", { name: /Add expense/ }));
    await waitFor(() => {
      expect(server.inbox.resolutions).toHaveLength(1);
    });
    const added = server.inbox.resolutions[0]?.body as { entryId: string };
    await waitFor(() => {
      expect(
        server.state.ledger.transactions.find(
          (item) => item.id === added.entryId,
        ),
      ).toMatchObject({
        title: "Metro",
        tripId: "mtl",
        note: "Party supplies",
        receipt: { name: "invoice-7.pdf" },
      });
    });
    expect((server.state.ledger.transactions.find((item) => item.id === added.entryId) as { receipt?: { id: string } } | undefined)?.receipt?.id).toContain("inv7");
    expect(server.state.ledger.recurring).toEqual([
      expect.objectContaining({ title: "Metro", frequency: "monthly" }),
    ]);
  });

  it("on the desktop lists the emailed receipts in place, and a purchase in another currency can't repeat", async () => {
    vi.stubGlobal(
      "matchMedia",
      vi.fn((query: string) => {
        const min = /min-width:\s*(\d+)px/.exec(query);
        return {
          matches: query.includes("pointer: coarse")
            ? false
            : min
              ? 1440 >= Number(min[1])
              : false,
          media: query,
          addEventListener: vi.fn(),
          removeEventListener: vi.fn(),
        };
      }),
    );
    inboxServer({
      ledger: withTrip,
      purchases: [
        purchase(2, { merchant: "Steam", amount: 3499, currency: "USD" }),
      ],
      items: [
        inboxItem(7, { subject: "Your Acme Store receipt for order 4412" }),
      ],
      rates: rates(),
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(
      await within(await purchaseList()).findByRole("button", {
        name: /^Steam/,
      }),
    );
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    await user.click(
      within(sheet).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    );
    // The row moves to the left column, filled; the page fills the right one.
    expect(
      within(sheet).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    ).toHaveAttribute("aria-current", "page");
    expect(
      within(sheet).getByRole("button", { name: /^Split/ }),
    ).toBeInTheDocument();
    expect(within(sheet).getByText("A photo or PDF")).toBeInTheDocument();
    const inbox = await within(sheet).findByRole("list", {
      name: "From Inbox",
    });
    expect(
      within(inbox).getByText(/· Order 4412 · 2 files$/),
    ).toBeInTheDocument();
    await user.click(
      within(inbox).getByRole("button", {
        name: "Attach the Acme Store receipt",
      }),
    );
    expect(within(inbox).getByText("Attached")).toBeInTheDocument();
    expect(within(sheet).getByText("invoice-7.pdf")).toBeInTheDocument();
    expect(
      within(sheet).getByText(
        "Paid in USD, it can't repeat: repeating expenses stay in CAD.",
      ),
    ).toBeInTheDocument();
    expect(
      within(sheet).getByRole("radio", { name: "Monthly" }),
    ).toBeDisabled();
    expect(
      within(sheet).getByRole("button", { name: /Add expense/ }),
    ).toBeInTheDocument();
  });

  it("sends the receipt and note with a household's expense, and makes its schedule from the next date", async () => {
    const server = inboxServer({
      ledger: withTrip,
      purchases: [purchase(1, { merchant: "Metro", amount: 5418 })],
      items: [inboxItem(7)],
      shared: {
        id: "s1",
        householdId: "h1",
        title: "x",
        totalCents: 100,
        date: "2026-11-01",
        revision: 1,
      },
    });
    const created: Record<string, unknown>[] = [];
    const rules: Record<string, unknown>[] = [];
    const base = server.fetchMock.getMockImplementation();
    server.fetchMock.mockImplementation((input, init) => {
      if (input === "/api/auth/me")
        return Promise.resolve(json({ email: ALEX, userId: "u1" }));
      if (input === "/api/households/h1/recurring" && init?.method === "POST") {
        const body = JSON.parse(init.body as string) as Record<string, unknown>;
        rules.push(body);
        return Promise.resolve(
          json(
            {
              rule: {
                ...body,
                id: "rule-1",
                householdId: "h1",
                active: true,
                revision: 1,
              },
            },
            201,
          ),
        );
      }
      if (input === "/api/households/h1/expenses" && init?.method === "POST") {
        const body = JSON.parse(init.body as string) as Record<string, unknown>;
        created.push(body);
        const total = Number(body["totalCents"]);
        return Promise.resolve(
          json(
            {
              expense: {
                id: "new-expense",
                householdId: "h1",
                title: body["title"],
                totalCents: total,
                payerUserId: "u1",
                splitMode: "equal",
                category: body["category"],
                note: body["note"],
                date: body["date"],
                splits: [
                  { userId: "u1", amountCents: Math.ceil(total / 2) },
                  { userId: "u2", amountCents: Math.floor(total / 2) },
                ],
                revision: 1,
                createdBy: "u1",
                createdAt: 1,
                updatedBy: "u1",
                updatedAt: 1,
                payments: [],
                paymentsClosed: false,
              },
            },
            201,
          ),
        );
      }
      return base ? base(input, init) : Promise.resolve(json({}, 404));
    });
    const user = userEvent.setup();
    renderApp("/receipts");
    await user.click(
      await within(await purchaseList()).findByRole("button", {
        name: /^Metro/,
      }),
    );
    const sheet = await screen.findByRole("dialog", { name: "Purchase" });
    await user.click(
      within(sheet).getByRole("button", { name: /^Split\s*Just me$/ }),
    );
    await waitFor(() => {
      expect(
        within(sheet).getByRole("option", { name: "Maison · 2 people · CAD" }),
      ).toBeInTheDocument();
    });
    await user.selectOptions(within(sheet).getByLabelText("Add to"), "h1");
    await screen.findByText(
      "Sam owes you $27.09. The expense is added to Maison for both of you.",
    );
    await user.click(
      within(sheet).getByRole("button", { name: /^Receipt, repeat, trip/ }),
    );
    const page = await screen.findByRole("dialog", {
      name: "Receipt, repeat, trip",
    });
    // A household's trip is the Split page's: no trip list here.
    expect(
      within(page).queryByRole("group", { name: "Trip" }),
    ).not.toBeInTheDocument();
    await user.click(
      await within(page).findByRole("button", {
        name: "Attach a receipt from your inbox",
      }),
    );
    await user.click(
      within(
        await screen.findByRole("dialog", {
          name: "Choose a receipt from your inbox",
        }),
      ).getByRole("button", { name: "Use invoice-7.pdf from Acme Store" }),
    );
    await user.click(within(page).getByRole("radio", { name: "Weekly" }));
    await user.type(within(page).getByLabelText("Note"), "Snacks");
    await user.click(within(page).getByRole("button", { name: "Done" }));
    await user.click(
      within(await screen.findByRole("dialog", { name: "Purchase" })).getByRole(
        "button",
        { name: /Add to Maison/ },
      ),
    );
    await waitFor(() => {
      expect(rules).toHaveLength(1);
    });
    expect(created[0]).toMatchObject({
      title: "Metro",
      totalCents: 5418,
      note: "Snacks",
      date: "2026-11-12",
    });
    expect(String(created[0]?.["receiptId"])).toContain("inv7");
    expect(rules[0]).toMatchObject({
      title: "Metro",
      totalCents: 5418,
      note: "Snacks",
      frequency: "weekly",
      nextDate: "2026-11-19",
    });
    expect(rules[0]).not.toHaveProperty("receiptId");
  });
});
