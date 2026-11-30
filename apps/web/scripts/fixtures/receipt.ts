// MAZ-296: the household and trip receipt (`householdReceipt`, `receiptCsv`). Kept beside
// generate-golden.ts, which writes it as contracts/fixtures/receipt.json. Inputs are curated here
// (the receipt cards' sample, with made-up people); each case's expectation is the whole receipt
// and its CSV, computed by the reference rule.
import { calculateHouseholdSplits } from "../../src/domain/households.ts";
import { householdReceipt, receiptCsv, type ReceiptExpense, type ReceiptInput } from "../../src/domain/receipt.ts";

export function receipts(generator: string) {
  const home = { name: "Home" };
  const groceries = { name: "Groceries" };
  const food = { name: "Food & drinks" };
  const transport = { name: "Transport" };
  const stay = { name: "Stay" };
  const fun = { name: "Fun" };
  const health = { name: "Health" };
  const apartment = ["u-jo", "u-max", "u-mira"];
  const lisbon = ["u-jo", "u-max", "u-mira", "u-sam"];
  let next = 0;
  const expense = (date: string, title: string, totalCents: number, payerUserId: string, category: { name: string }, ids: string[], extra: Partial<ReceiptExpense> = {}): ReceiptExpense => ({
    id: `e${String(++next).padStart(2, "0")}`, date, title, totalCents, payerUserId, category,
    splits: calculateHouseholdSplits(totalCents, { mode: "equal", memberIds: ids }), ...extra,
  });
  const apartmentMembers = [{ userId: "u-max", name: "Max" }, { userId: "u-mira", name: "Mira" }, { userId: "u-jo", name: "Jo" }];
  const november: ReceiptExpense[] = [
    expense("2026-11-01", "Rent", 290000, "u-max", home, apartment, {
      splits: calculateHouseholdSplits(290000, { mode: "percent", allocations: [{ userId: "u-max", percentBasisPoints: 5000 }, { userId: "u-mira", percentBasisPoints: 2500 }, { userId: "u-jo", percentBasisPoints: 2500 }] }),
    }),
    expense("2026-11-02", "Internet", 6510, "u-mira", home, apartment),
    expense("2026-11-03", "Costco run", 18420, "u-jo", groceries, apartment),
    expense("2026-11-04", "Hydro", 9630, "u-mira", home, apartment),
    expense("2026-11-06", "Cleaning supplies", 4170, "u-mira", home, apartment),
    expense("2026-11-08", "Pizza night", 5460, "u-max", food, apartment),
    expense("2026-11-10", "Amazon.com", 4200, "u-jo", home, apartment, { originalAmount: 2999, originalCurrency: "USD", rate: "1.4004" }),
    expense("2026-11-12", "Metro", 13245, "u-max", groceries, apartment),
    expense("2026-11-15", "Hardware store", 3840, "u-jo", home, apartment),
    expense("2026-11-18", "Gas bill", 7290, "u-mira", home, apartment),
    expense("2026-11-21", "IGA", 11820, "u-jo", groceries, apartment),
    expense("2026-11-24", "Plants", 4770, "u-max", home, apartment),
    expense("2026-11-26", "Housewarming wine", 3600, "u-mira", food, apartment),
    expense("2026-11-28", "Metro", 9660, "u-max", groceries, apartment),
    // Another month and a deleted expense: neither is on November's receipt.
    expense("2026-10-30", "October rent", 290000, "u-max", home, apartment),
    expense("2026-11-20", "Deleted takeout", 4000, "u-jo", food, apartment, { deletedAt: "2026-11-21T10:00:00Z" }),
  ];
  const trip: ReceiptExpense[] = [
    expense("2026-11-13", "Pastéis de Belém", 2816, "u-jo", food, lisbon, { originalAmount: 1840, originalCurrency: "EUR", rate: "1.5304" }),
    expense("2026-10-02", "Flights", 82400, "u-sam", transport, lisbon),
    expense("2026-10-08", "Apartment in Alfama", 36800, "u-max", stay, lisbon),
    expense("2026-11-03", "Travel insurance", 2240, "u-mira", health, lisbon),
    expense("2026-11-14", "Tram 28 day passes", 4224, "u-mira", transport, lisbon, { originalAmount: 2760, originalCurrency: "EUR", rate: "1.5304" }),
    expense("2026-11-15", "Dinner in Bairro Alto", 21728, "u-max", food, lisbon, { originalAmount: 14200, originalCurrency: "EUR", rate: "1.5301" }),
    expense("2026-11-16", "Sintra train", 2940, "u-sam", transport, lisbon, { originalAmount: 1920, originalCurrency: "EUR", rate: "1.5313" }),
    expense("2026-11-17", "Fado night", 14688, "u-jo", fun, lisbon, { originalAmount: 9600, originalCurrency: "EUR", rate: "1.5300" }),
    expense("2026-11-18", "Pingo Doce", 5932, "u-mira", groceries, lisbon, { originalAmount: 3877, originalCurrency: "EUR", rate: "1.5300" }),
  ];
  const lisbonMembers = [{ userId: "u-max", name: "Max" }, { userId: "u-sam", name: "Sam" }, { userId: "u-mira", name: "Mira" }, { userId: "u-jo", name: "Jo" }];
  const inputs: { name: string; input: ReceiptInput }[] = [
    { name: "a household's month, oldest first, with a rent share and a line paid in US dollars", input: { currency: "CAD", members: apartmentMembers, expenses: november, reimbursements: [], month: "2026-11" } },
    { name: "a household's month with a recorded reimbursement settles only what's left", input: {
      currency: "CAD", members: apartmentMembers, expenses: november, month: "2026-11",
      reimbursements: [{ fromUserId: "u-mira", toUserId: "u-max", amountCents: 50000, month: "2026-11" }, { fromUserId: "u-jo", toUserId: "u-max", amountCents: 10000, month: "2026-10" }],
    } },
    { name: "an empty month prints no lines, no shares and nothing to settle", input: { currency: "CAD", members: apartmentMembers, expenses: november, reimbursements: [], month: "2026-06" } },
    { name: "a whole trip, in every month, with euros and the trip's currency", input: {
      currency: "CAD", members: lisbonMembers, expenses: trip,
      reimbursements: [{ fromUserId: "u-jo", toUserId: "u-sam", amountCents: 15000, month: "2026-11" }],
    } },
    { name: "a settled trip has nothing to settle", input: {
      currency: "EUR", members: [{ userId: "u-max", name: "Max" }, { userId: "u-sam", name: "Sam" }],
      expenses: [expense("2026-07-01", "Ferry", 4000, "u-max", transport, ["u-max", "u-sam"]), expense("2026-07-02", "Lunch", 4000, "u-sam", food, ["u-max", "u-sam"])],
      reimbursements: [],
    } },
    { name: "a yen trip with a former member, a zero share and text a spreadsheet would read as a formula", input: {
      currency: "JPY", members: [{ userId: "u-max", name: "Max" }, { userId: "u-sam", name: "Sam, \"the planner\"" }],
      expenses: [
        expense("2026-04-02", "=Ramen", 3600, "u-gone", food, ["u-max", "u-sam", "u-gone"]),
        expense("2026-04-03", "Temple, entry", 1000, "u-max", fun, ["u-max", "u-sam"], { splits: [{ userId: "u-max", amountCents: 1000 }, { userId: "u-sam", amountCents: 0 }] }),
        expense("2026-04-03", "Bento", 2400, "u-sam", food, ["u-max", "u-sam"], { originalAmount: 2400, originalCurrency: "JPY", rate: "1" }),
      ],
      reimbursements: [],
    } },
  ];
  return {
    generator,
    description: "The household and trip receipt (MAZ-296, `householdReceipt` and `receiptCsv` in apps/web/src/domain/receipt.ts). A household's receipt is one month (`month`); a trip's has no month and covers every expense and reimbursement of the trip. Deleted expenses and other months are left out. Lines are oldest first (then by title, then id); `evenSplit` is true when every share is within one minor unit of the others; `original` is the amount paid in another currency (absent when it's the receipt's own). Shares and people follow the members' order, then former members by id; members with no share leave `shares`. Settle up is the suggested payments (calculateMonthlyBalances or calculateTripBalances, then suggestReimbursements) after recorded reimbursements, ordered by the payer's then the payee's place in that order. Categories are largest first, ties by name, with whole percentages rounded half away from zero. The CSV is the entries CSV's format: a UTF-8 BOM, CRLF, RFC 4180 quoting, an apostrophe before text starting with = + - @ tab or CR, the currency's decimals, then one share column per person (\"<name> share\"); a former member is \"Former member\". Amounts are integer minor units.",
    cases: inputs.map(({ name, input }) => ({ name, input, expected: householdReceipt(input), csv: receiptCsv(input) })),
  };
}
