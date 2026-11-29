// @vitest-environment node
import { describe, expect, it } from "vitest";
import { removeSchedule, saveSchedule, setScheduleActive } from "@domain/commands.ts";
import { materialize, type Ledger, type Recurring } from "@domain/ledger.ts";
import { recurringSuggestions } from "@domain/suggestions.ts";
import {
  acceptedRule,
  addSchedule,
  cadenceLabel,
  checkDraft,
  datesDueBy,
  draftFromRule,
  draftFromSuggestion,
  editedRule,
  emptyDraft,
  foreignShare,
  newRule,
  relativeDay,
  renewsSoonIn,
  resumeDate,
  rowAmount,
  scheduleRate,
  seenLabel,
  sortSchedules,
  suggestionCadence,
  upcomingDates,
  type ScheduleDraft,
} from "../src/features/recurring/model";

/** Synthetic data only. */
const TODAY = "2026-11-10";
const ledger = (extra: Partial<Ledger> = {}): Ledger => ({
  version: 4,
  currency: "CAD",
  accounts: [{ id: "visa", name: "Visa", type: "credit" }],
  trips: [],
  categories: [
    { id: "home", name: "Home", icon: "home-outline", color: "#C6953A", kind: "expense" },
    { id: "salary", name: "Salary", icon: "briefcase-outline", color: "#6C9C79", kind: "income" },
    { id: "investments", name: "Investments", icon: "trending-up-outline", color: "#678DB1", kind: "investment" },
  ],
  transactions: [],
  recurring: [],
  ...extra,
});
const rule = (extra: Partial<Recurring> = {}): Recurring => ({
  id: "net",
  title: "Internet",
  kind: "expense",
  total: 6500,
  share: 6500,
  categoryId: "home",
  accountId: "visa",
  date: "2026-03-18",
  note: "",
  frequency: "monthly",
  nextDate: "2026-11-18",
  anchorDay: 18,
  active: true,
  ...extra,
});
const draft = (extra: Partial<ScheduleDraft> = {}): ScheduleDraft => ({ ...emptyDraft(ledger(), TODAY), title: "Internet", amount: "65", categoryId: "home", ...extra });
const build = (value: ScheduleDraft, on = ledger(), editing?: Recurring) => {
  const result = checkDraft(value, on, TODAY, editing);
  if (!result.built) throw new Error(JSON.stringify(result.errors));
  return result.built;
};

describe("dates and labels", () => {
  it("describes each cadence with its anchor", () => {
    expect(cadenceLabel(rule())).toBe("Every month on the 18th");
    expect(cadenceLabel(rule({ frequency: "weekly", nextDate: "2026-11-17" }))).toBe("Every week on Tuesday");
    expect(cadenceLabel(rule({ frequency: "yearly", nextDate: "2027-03-18" }))).toBe("Every year on Mar 18");
    expect(cadenceLabel(rule({ anchorDay: 31, nextDate: "2026-11-30" }))).toBe("Every month on the 31st (the last day in shorter months)");
    expect(cadenceLabel(rule({ anchorDay: 22 }))).toContain("22nd");
    expect(cadenceLabel(rule({ anchorDay: 11 }))).toContain("11th");
  });

  it("keeps the anchor day through short months and leap years", () => {
    expect(upcomingDates(rule({ nextDate: "2027-01-31", anchorDay: 31 }), 4)).toEqual(["2027-01-31", "2027-02-28", "2027-03-31", "2027-04-30"]);
    expect(upcomingDates(rule({ nextDate: "2028-01-30", anchorDay: 30 }), 3)).toEqual(["2028-01-30", "2028-02-29", "2028-03-30"]);
    expect(upcomingDates(rule({ frequency: "yearly", nextDate: "2028-02-29", anchorDay: 29 }), 3)).toEqual(["2028-02-29", "2029-02-28", "2030-02-28"]);
    expect(upcomingDates(rule({ frequency: "weekly", nextDate: "2026-12-29", anchorDay: 29 }), 3)).toEqual(["2026-12-29", "2027-01-05", "2027-01-12"]);
    // Nothing past the ledger's last day.
    expect(upcomingDates(rule({ frequency: "yearly", nextDate: "2100-06-01", anchorDay: 1 }), 3)).toEqual(["2100-06-01"]);
  });

  it("skips paused dates when resuming, as the shared setScheduleActive does", () => {
    const paused = rule({ active: false, nextDate: "2026-09-18" });
    expect(resumeDate(paused, TODAY)).toBe("2026-11-18");
    const resumed = setScheduleActive("net", true, TODAY)(ledger({ recurring: [paused] }));
    expect(resumed.recurring[0]?.nextDate).toBe(resumeDate(paused, TODAY));
    expect(materialize(resumed, TODAY).transactions).toEqual([]);
  });

  it("lists the dates a backdated schedule records at once, as materialize does", () => {
    expect(datesDueBy("2026-09-30", "monthly", 30, TODAY)).toEqual(["2026-09-30", "2026-10-30"]);
    expect(datesDueBy("2026-11-11", "monthly", 11, TODAY)).toEqual([]);
    const created = materialize(addSchedule(newRule(draft({ date: "2026-09-30" }), build(draft({ date: "2026-09-30" })), "r"))(ledger()), TODAY);
    expect(created.transactions.map((entry) => entry.id)).toEqual(["r:2026-09-30", "r:2026-10-30"]);
    expect(created.recurring[0]?.nextDate).toBe("2026-11-30");
  });

  it("says how far away a date is", () => {
    expect(relativeDay("2026-11-10", TODAY)).toBe("today");
    expect(relativeDay("2026-11-11", TODAY)).toBe("tomorrow");
    expect(relativeDay("2026-11-19", TODAY)).toBe("in 9 days");
    // Across a daylight-saving change.
    expect(relativeDay("2027-03-20", "2027-03-10")).toBe("in 10 days");
  });

  it("orders active schedules by next date, then paused ones by name", () => {
    const list = sortSchedules([rule({ id: "b", title: "Gym", active: false }), rule({ id: "c", nextDate: "2026-12-06" }), rule({ id: "a", nextDate: "2026-11-15" }), rule({ id: "d", title: "Art", active: false })]);
    expect(list.map((item) => item.id)).toEqual(["a", "c", "d", "b"]);
  });
});

describe("the schedule draft", () => {
  it("checks every field and names what to fix", () => {
    const { errors } = checkDraft(draft({ title: " ", amount: "0", date: "2026-02-30", categoryId: "salary", accountId: "gone", note: "x".repeat(1001) }), ledger(), TODAY);
    expect(errors).toEqual({
      title: "Add a name for this schedule.",
      amount: "Enter an amount greater than zero.",
      date: "Choose a valid date between 2000 and 2100.",
      categoryId: "Choose a category.",
      accountId: "This account was removed on another device. Choose another account.",
      note: "Use up to 1000 characters for the note.",
    });
    expect(checkDraft(draft({ amount: "12.345" }), ledger(), TODAY).errors.amount).toBe("Enter an amount with up to two decimal places.");
    expect(checkDraft(draft({ split: "amount", shareInput: "70" }), ledger(), TODAY).errors.share).toBe("Your share cannot exceed the receipt total.");
    expect(checkDraft(draft({ split: "equal", shareInput: "1" }), ledger(), TODAY).errors.share).toBe("Split between 2 and 100 people.");
  });

  it("builds income, expense and investment rules anchored on the first date", () => {
    expect(newRule(draft({ split: "percent", shareInput: "50" }), build(draft({ split: "percent", shareInput: "50" })), "r")).toMatchObject({ total: 6500, share: 3250, nextDate: TODAY, anchorDay: 10, active: true, date: TODAY });
    const income = draft({ kind: "income", categoryId: "salary", title: "Payday", amount: "2250", date: "2026-11-15" });
    expect(newRule(income, build(income), "p")).toMatchObject({ kind: "income", share: 225000, anchorDay: 15 });
    const invest = draft({ kind: "investment", categoryId: "investments", frequency: "weekly", accountId: "visa" });
    expect(newRule(invest, build(invest), "i")).toMatchObject({ kind: "investment", frequency: "weekly", accountId: "visa" });
    expect(newRule(draft(), build(draft()), "n")).not.toHaveProperty("accountId");
  });

  it("edits keep the first date and the anchor unless the next date moves, and only touch future dates", () => {
    const original = rule({ anchorDay: 31, nextDate: "2026-11-30" });
    const recorded = { id: "net:2026-10-31", title: "Internet", kind: "expense" as const, total: 6500, share: 6500, categoryId: "home", accountId: "visa", date: "2026-10-31", note: "", recurringId: "net" };
    const start = ledger({ recurring: [original], transactions: [recorded] });
    const same = draftFromRule(original, "CAD");
    const priced = { ...same, amount: "70", accountId: "" };
    const edited = editedRule(original, priced, build(priced, start, original));
    expect(edited).toMatchObject({ total: 7000, anchorDay: 31, nextDate: "2026-11-30", date: "2026-03-18" });
    expect(edited).not.toHaveProperty("accountId");
    const after = materialize(saveSchedule(edited, original)(start), TODAY);
    expect(after.transactions).toEqual([recorded]);

    const moved = { ...same, date: "2026-11-20" };
    expect(editedRule(original, moved, build(moved, start, original)).anchorDay).toBe(20);
    // Changing the cadence re-anchors on the next date too, even when the date stays.
    const recadenced = { ...same, frequency: "weekly" as const };
    expect(editedRule(original, recadenced, build(recadenced, start, original)).anchorDay).toBe(30);
    expect(checkDraft({ ...same, date: "2026-11-01" }, start, TODAY, original).errors.date).toBe("Choose today or a later date. Past entries aren't recorded again.");
    // Saving over a version changed elsewhere is refused by the shared command.
    expect(() => saveSchedule(edited, original)(ledger({ recurring: [{ ...original, title: "Fibre" }] }))).toThrow("changed on another device");
  });

  it("reads a rule back into the draft, with a split share as an amount", () => {
    expect(draftFromRule(rule({ total: 6500, share: 3250 }), "CAD")).toMatchObject({ amount: "65.00", split: "amount", shareInput: "32.50", accountId: "visa", date: "2026-11-18" });
    expect(draftFromRule(rule({ kind: "income", categoryId: "salary", accountId: undefined }), "CAD")).toMatchObject({ split: "full", accountId: "" });
  });

  it("records an equal split's people on the rule and its occurrences, and drops them when the split changes (MAZ-272)", () => {
    const equal = draft({ split: "equal", shareInput: "2" });
    const created = newRule(equal, build(equal), "net");
    expect(created).toMatchObject({ share: 3250, participants: 2 });
    expect(draftFromRule(created, "CAD")).toMatchObject({ split: "equal", shareInput: "2" });
    const recorded = materialize(ledger({ recurring: [{ ...created, nextDate: "2026-11-10" }] }), TODAY).transactions;
    expect(recorded).toEqual([expect.objectContaining({ id: "net:2026-11-10", participants: 2 })]);
    const byAmount = { ...draftFromRule(created, "CAD"), split: "amount" as const, shareInput: "30" };
    expect(editedRule(created, byAmount, build(byAmount, ledger({ recurring: [created] }), created))).not.toHaveProperty("participants");
    const income = { ...draft({ kind: "income", categoryId: "salary", split: "equal", shareInput: "2" }) };
    expect(newRule(income, build(income), "p")).not.toHaveProperty("participants");
  });

  it("adds a schedule only if its category and account still exist, and removing keeps recorded entries", () => {
    const item = rule({ id: "new" });
    expect(() => addSchedule(item)(ledger({ accounts: [] }))).toThrow("payment account was removed");
    expect(() => addSchedule({ ...item, categoryId: "gone" })(ledger())).toThrow("category was removed");
    const once = addSchedule(item)(ledger());
    expect(addSchedule(item)(once).recurring).toHaveLength(1);
    const recorded = materialize({ ...once, recurring: [{ ...item, nextDate: "2026-11-01", anchorDay: 1 }] }, TODAY);
    const removed = removeSchedule("new")(recorded);
    expect(removed.recurring).toEqual([]);
    expect(removed.transactions.map((entry) => entry.id)).toEqual(["new:2026-11-01"]);
  });
});

describe("rowAmount", () => {
  it("signs expenses and income like the card, and leaves investments unsigned (MAZ-177)", () => {
    expect(rowAmount("expense", 6500)).toEqual({ cents: -6500, signed: true });
    expect(rowAmount("income", 225000)).toEqual({ cents: 225000, signed: true });
    expect(rowAmount("investment", 20000)).toEqual({ cents: 20000 });
  });
});

describe("suggestions (MAZ-290)", () => {
  const entry = (id: string, title: string, kind: "expense" | "income", share: number, date: string, categoryId = "home") => ({ id, title, kind, total: share, share, categoryId, accountId: "visa", date, note: "" });
  const book = ledger({
    transactions: [
      entry("n1", "Netflix", "expense", 1549, "2026-07-31"),
      entry("n2", "Netflix", "expense", 1549, "2026-08-31"),
      entry("n3", "Netflix", "expense", 1699, "2026-09-30"),
      entry("n4", "Netflix", "expense", 1699, "2026-10-31"),
      ...["2026-10-07", "2026-10-14", "2026-10-21", "2026-10-28", "2026-11-04"].map((date, index) => entry(`t${String(index)}`, "Tutoring", "income", 6000, date, "salary")),
    ],
  });
  const suggestions = recurringSuggestions(book, TODAY);
  const netflix = suggestions.find((item) => item.kind === "expense");
  const tutoring = suggestions.find((item) => item.kind === "income");

  it("words the cadence and how often it was seen as the cards do", () => {
    expect(netflix && suggestionCadence(netflix)).toBe("Every month, around the 31st");
    expect(tutoring && suggestionCadence(tutoring)).toBe("Every week, on Wednesdays");
    expect(suggestionCadence({ frequency: "yearly", nextDate: "2027-03-18", anchorDay: 18 })).toBe("Every year, around Mar 18");
    expect(netflix && seenLabel(netflix, TODAY)).toBe("Seen 4 times since Jul 31");
    expect(seenLabel({ count: 3, firstDate: "2025-12-03" }, TODAY)).toBe("Seen 3 times since Dec 3, 2025");
  });

  it("fills in the form from a suggestion and saves a rule that keeps its anchor day", () => {
    if (!netflix) throw new Error("no Netflix suggestion");
    const draft = draftFromSuggestion(netflix, "CAD");
    expect(draft).toMatchObject({ kind: "expense", title: "Netflix", amount: "16.99", date: "2026-11-30", frequency: "monthly", categoryId: "home", accountId: "visa", split: "full" });
    const { built } = checkDraft(draft, book, TODAY);
    if (!built) throw new Error("draft refused");
    // Nov 30 is the last day of November: the schedule stays on the 31st.
    expect(acceptedRule(netflix, draft, built, "r1")).toMatchObject({ id: "r1", nextDate: "2026-11-30", date: "2026-11-30", anchorDay: 31, total: 1699, share: 1699 });
    // A date moved in the form anchors on the new day, as any new schedule.
    expect(acceptedRule(netflix, { ...draft, date: "2026-12-05" }, built, "r2")).toMatchObject({ nextDate: "2026-12-05", anchorDay: 5 });
  });
});

describe("renews soon (MAZ-290)", () => {
  const yearly = (nextDate: string, extra: Partial<{ active: boolean; frequency: "weekly" | "monthly" | "yearly" }> = {}) => ({ active: true, frequency: "yearly" as const, nextDate, ...extra });

  it("counts the days left while an active yearly schedule renews within 7 days", () => {
    expect(renewsSoonIn(yearly("2026-11-13"), TODAY)).toBe(3);
    expect(renewsSoonIn(yearly("2026-11-10"), TODAY)).toBe(0);
    expect(renewsSoonIn(yearly("2026-11-17"), TODAY)).toBe(7);
  });

  it("never says soon outside the window, while paused, or for monthly and weekly schedules", () => {
    expect(renewsSoonIn(yearly("2026-11-18"), TODAY)).toBeNull();
    expect(renewsSoonIn(yearly("2026-11-09"), TODAY)).toBeNull();
    expect(renewsSoonIn(yearly("2026-11-13", { active: false }), TODAY)).toBeNull();
    expect(renewsSoonIn(yearly("2026-11-13", { frequency: "monthly" }), TODAY)).toBeNull();
    expect(renewsSoonIn(yearly("2026-11-13", { frequency: "weekly" }), TODAY)).toBeNull();
  });
});

describe("schedules in a home currency without cents (contract 2.7.0)", () => {
  it("reads and writes yen and dinar amounts in their minor units", () => {
    const yen = ledger({ currency: "JPY" });
    const check = (extra: Partial<ScheduleDraft>, on: Ledger) => checkDraft({ ...emptyDraft(on, TODAY), title: "Rent", categoryId: "home", ...extra }, on, TODAY);
    expect(check({ amount: "85000", split: "amount", shareInput: "42500" }, yen).built).toMatchObject({ total: 85000, share: 42500 });
    expect(check({ amount: "85000.5" }, yen).errors.amount).toBe("Enter a whole amount, with no decimal places.");
    expect(check({ amount: "1201", split: "equal", shareInput: "2" }, yen).built).toMatchObject({ total: 1201, share: 601, participants: 2 });
    const dinar = ledger({ currency: "KWD" });
    expect(check({ amount: "12.345", split: "percent", shareInput: "50" }, dinar).built).toMatchObject({ total: 12345, share: 6173 });
    expect(check({ amount: "12.3456" }, dinar).errors.amount).toBe("Enter an amount with up to three decimal places.");
    const rule = { id: "r", title: "Rent", kind: "expense" as const, total: 85000, share: 42500, categoryId: "home", note: "", date: TODAY, frequency: "monthly" as const, nextDate: TODAY, anchorDay: 10, active: true };
    expect(draftFromRule(rule, "JPY")).toMatchObject({ amount: "85000", split: "amount", shareInput: "42500" });
    expect(draftFromRule({ ...rule, total: 12345, share: 12345 }, "KWD")).toMatchObject({ amount: "12.345", split: "full" });
  });
});

describe("schedules in another currency (contract 2.8.0)", () => {
  // Music, US$10.99 a month to a CAD ledger, as on the recurring-currencies cards.
  const usd = (extra: Partial<ScheduleDraft> = {}) => draft({ title: "Music", amount: "10.99", currency: "USD", ...extra });

  it("converts the amount at the rate it's saved with and keeps the amount, currency and rate", () => {
    const built = checkDraft(usd(), ledger(), TODAY, undefined, "1.3742").built;
    expect(built).toMatchObject({ total: 1510, share: 1510, foreign: { originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" } });
    if (!built) throw new Error("expected a schedule");
    const saved = newRule(usd(), built, "music");
    expect(saved).toMatchObject({ originalAmount: 1099, originalCurrency: "USD", rate: "1.3742", total: 1510 });
    expect(saved).not.toHaveProperty("rateStatus");
  });

  it("asks for a rate when none is known, and a typed one wins", () => {
    expect(checkDraft(usd(), ledger(), TODAY).errors.rate).toBe("Enter the exchange rate.");
    expect(checkDraft(usd({ rateInput: "abc" }), ledger(), TODAY).errors.rate).toBe("Enter a rate with up to eight decimal places.");
    expect(checkDraft(usd({ rateInput: "1,40" }), ledger(), TODAY, undefined, "1.3742").built?.foreign?.rate).toBe("1.4");
  });

  it("types an amount share in the schedule's currency and an equal split on the home total", () => {
    expect(checkDraft(usd({ split: "amount", shareInput: "5" }), ledger(), TODAY, undefined, "1.3742").built?.share).toBe(687);
    expect(checkDraft(usd({ split: "equal", shareInput: "2" }), ledger(), TODAY, undefined, "1.3742").built).toMatchObject({ share: 755, participants: 2 });
  });

  it("parses the amount in the schedule's currency's decimals", () => {
    expect(checkDraft(usd({ currency: "JPY", amount: "1200.5" }), ledger(), TODAY, undefined, "0.00906283").errors.amount).toBe("Enter a whole amount, with no decimal places.");
    expect(checkDraft(usd({ currency: "JPY", amount: "1200" }), ledger(), TODAY, undefined, "0.00906283").built?.total).toBe(1088);
  });

  it("reopens a schedule in its own currency, and switching it home drops the foreign fields", () => {
    const music = rule({ title: "Music", total: 1510, share: 755, participants: 2, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" });
    expect(draftFromRule(music, "CAD")).toMatchObject({ amount: "10.99", currency: "USD", split: "equal", shareInput: "2", rateInput: null });
    const byAmount = rule({ total: 1510, share: 687, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" });
    expect(draftFromRule(byAmount, "CAD")).toMatchObject({ split: "amount", shareInput: "5.00" });
    const home = { ...draftFromRule(music, "CAD"), currency: null, amount: "15.10" };
    const built = build(home, ledger({ recurring: [music] }), music);
    const edited = editedRule(music, home, built);
    expect(edited).not.toHaveProperty("originalCurrency");
    expect(edited).not.toHaveProperty("rate");
    expect(edited.total).toBe(1510);
  });

  it("picks the latest rate, else the last one used, else one to type", () => {
    expect(scheduleRate({ state: "rate", rate: { rate: "1.3742", status: "published", rateDate: TODAY, source: "European Central Bank", reason: null } }, "1.35")).toEqual({ kind: "latest", rate: "1.3742", source: "European Central Bank" });
    expect(scheduleRate({ state: "manual", reason: "off" }, "1.35")).toEqual({ kind: "last", rate: "1.35", reason: "off" });
    expect(scheduleRate({ state: "manual", reason: "off" }, null)).toEqual({ kind: "typed", reason: "off" });
    expect(scheduleRate({ state: "loading" }, "1.35")).toEqual({ kind: "loading" });
  });

  it("shows your share in the schedule's currency and at today's rate", () => {
    const music = rule({ total: 1510, share: 1510, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742" });
    expect(foreignShare(music, "CAD", null)).toEqual({ amount: 1099, currency: "USD", today: 1510 });
    expect(foreignShare(music, "CAD", "1.4")).toEqual({ amount: 1099, currency: "USD", today: 1539 });
    expect(foreignShare({ ...music, share: 755 }, "CAD", null)).toEqual({ amount: 550, currency: "USD", today: 756 });
    expect(foreignShare(rule(), "CAD", "1.4")).toBeNull();
  });

  it("records each entry at the last rate used for its currency, marked provisional (materialize)", () => {
    const music = rule({ id: "music", title: "Music", total: 1510, share: 1510, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742", nextDate: "2026-11-10", anchorDay: 10 });
    const after = materialize(ledger({ recurring: [music] }), TODAY);
    expect(after.transactions).toEqual([expect.objectContaining({ id: "music:2026-11-10", total: 1510, originalAmount: 1099, originalCurrency: "USD", rate: "1.3742", rateStatus: "provisional", rateDate: "2026-11-10" })]);
  });
});
