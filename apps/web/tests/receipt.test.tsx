import { screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { createHouseholdServer, type HouseholdServer } from "./fakes/householdServer";
import { ALEX, bodyOf, json, renderApp, stubServer } from "./render";

// MAZ-296: Print receipt on a household, against the fake household server. The numbers are the
// shared rule's (tests/domain/receipt.test.ts); this checks the button, the dialog, the month,
// Subtotals, an empty month and the Excel download. Synthetic accounts and amounts only.

const BEA = "bea@example.test";
let server: HouseholdServer;

function serve() {
  return stubServer((url, init) => {
    if (!url.startsWith("/api/households") && url !== "/api/ledger") return undefined;
    const result = server.handle(ALEX, init?.method ?? "GET", url, (bodyOf(init) ?? {}) as Record<string, unknown>);
    return json(result.body, result.status);
  });
}

/** Maison with Alex (creator) and Bea, from 2026-09-01, and two October expenses. */
function seed() {
  const now = Date.now();
  vi.setSystemTime(new Date("2026-09-01T12:00:00Z"));
  const created = server.handle(ALEX, "POST", "/api/households", { name: "Maison", currency: "CAD" }).body as { household: { id: string } };
  const id = created.household.id;
  const invite = server.handle(ALEX, "POST", `/api/households/${id}/invites`).body as { code: string };
  server.handle(BEA, "POST", "/api/households/join", { code: invite.code });
  vi.setSystemTime(now);
  const add = (email: string, title: string, totalCents: number, date: string) =>
    server.handle(email, "POST", `/api/households/${id}/expenses`, {
      title,
      totalCents,
      payerUserId: server.userId(email),
      splitMode: "equal",
      date,
      category: { name: "Home", icon: "home", color: "#C27C4E" },
      note: "Never on the receipt",
    });
  add(ALEX, "Rent", 200000, "2026-10-01");
  add(BEA, "Internet", 6000, "2026-10-04");
  return id;
}

function stubWidth(width: number) {
  vi.stubGlobal(
    "matchMedia",
    vi.fn((query: string) => {
      const min = /min-width:\s*(\d+)px/.exec(query);
      return { matches: min && !query.includes("pointer: coarse") ? width >= Number(min[1]) : false, media: query, addEventListener: vi.fn(), removeEventListener: vi.fn() };
    }),
  );
}

beforeEach(() => {
  vi.useFakeTimers({ toFake: ["Date"] });
  vi.setSystemTime(new Date("2026-10-20T12:00:00Z"));
  server = createHouseholdServer();
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

describe("household receipt (MAZ-296)", () => {
  it("prints the month from the top bar, with Subtotals, another month and the Excel file", async () => {
    stubWidth(1440);
    const id = seed();
    serve();
    const user = userEvent.setup();
    renderApp(`/households/${id}`);
    await user.click(await screen.findByRole("button", { name: "Print receipt" }));
    const dialog = await screen.findByRole("dialog", { name: "Receipt Maison" });
    const paper = await within(dialog).findByRole("document", { name: "Receipt for Maison" });
    expect(paper).toHaveTextContent("HOUSEHOLD RECEIPT");
    expect(paper).toHaveTextContent("OCTOBER 1–31, 2026");
    expect(paper).toHaveTextContent("2 ITEMS");
    expect(paper).toHaveTextContent("$2,060.00");
    expect(paper).toHaveTextContent("bea pays alex");
    expect(paper).toHaveTextContent("970.00");
    expect(paper).not.toHaveTextContent("Never on the receipt");
    expect(within(dialog).getByText("Only shared expenses. Penny leaves out notes, receipt files, accounts and Only you entries.")).toBeInTheDocument();

    await user.click(within(dialog).getByRole("button", { name: "Subtotals" }));
    expect(within(dialog).getByRole("button", { name: "Subtotals" })).toHaveAttribute("aria-pressed", "true");
    expect(within(dialog).getByRole("document", { name: "Subtotals for Maison" })).toHaveTextContent("BY PERSON");

    const created: Blob[] = [];
    vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: vi.fn((blob: Blob) => { created.push(blob); return "blob:receipt"; }), revokeObjectURL: vi.fn() }));
    const click = vi.spyOn(HTMLAnchorElement.prototype, "click").mockImplementation(() => undefined);
    await user.click(within(dialog).getByRole("button", { name: /^Download for Excel/ }));
    expect(click).toHaveBeenCalled();
    const csv = await created[0]?.text();
    expect(csv).toContain("Date,Title,Category,Paid by,Amount,Currency");
    expect(csv).toContain("2026-10-04,Internet,Home,bea,60.00,CAD");
    expect(within(dialog).getByRole("status")).toHaveTextContent(/maison-2026-10\.csv/);

    await user.selectOptions(within(dialog).getByRole("combobox", { name: "Month" }), "2026-09");
    expect(await within(dialog).findByText("No shared expenses in September")).toBeInTheDocument();
    expect(within(dialog).getByRole("button", { name: /^Download for Excel/ })).toBeDisabled();
    expect(within(dialog).getByRole("button", { name: "Subtotals" })).toBeDisabled();
    expect(within(dialog).getByRole("button", { name: "Previous month" })).toBeDisabled();
    await user.click(within(dialog).getByRole("button", { name: "Next month" }));
    await waitFor(() => {
      // Subtotals stays picked: the empty month showed the receipt only.
      expect(within(dialog).getByRole("document", { name: "Subtotals for Maison" })).toHaveTextContent("$2,060.00");
    });
  });

  it("lists Print receipt in the … menu on phones", async () => {
    stubWidth(390);
    const id = seed();
    serve();
    const user = userEvent.setup();
    renderApp(`/households/${id}`);
    await user.click(await screen.findByRole("button", { name: "Household actions" }));
    await user.click(within(screen.getByRole("list", { name: "Household actions" })).getByRole("button", { name: "Print receipt" }));
    expect(await screen.findByRole("dialog", { name: "Receipt Maison" })).toBeInTheDocument();
  });
});
