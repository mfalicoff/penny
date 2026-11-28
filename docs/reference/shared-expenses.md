# Shared expenses, splits and personal projections (MAZ-57)

The .NET API serves the shared-expense operations: expense list, read, create, update (including moves between households), soft delete, individual share payments and the personal projection. Paths, envelopes, status codes and messages are those of `contracts/openapi.json`, in a fixed check order. See the [behavior notes](#behavior-notes) below.

Code: `Domain/Households` (`HouseholdSplits`, `ExpenseSplit`, `ExpenseReader`, `MembershipWindow`, `RecurringDates`), `Application/Households/SharedExpenseService` (rules, check order, audit, outbox), `Persistence/Repositories/PostgresSharedExpenseRepository` and `PostgresSharedExpenseTransaction` (transactions, locks, compare-and-increment), `Api/Controllers/HouseholdExpensesController`. Tests: `UnitTests/Households` (golden splits, readers, membership windows, recurrence dates) and the real-PostgreSQL `IntegrationTests/Controllers/SharedExpense*Tests`, `HouseholdProjectionTests`.

Month recaps, monthly reimbursements and the audit endpoint are MAZ-58 ([settlement](settlement.md)). Not part of this port: receipt upload/download (MAZ-60) and push delivery (MAZ-61); those routes still answer `404 API route not found.` in .NET. Shared recurring rule writes and the occurrence runner are MAZ-59 ([shared recurrence](shared-recurrence.md)); search is MAZ-121.

## Endpoints

All operations require a session (cookie or bearer). Errors use `{error: string}`.

| Operation | Route | Success | Who |
| --- | --- | --- | --- |
| `getApiHouseholdsIdExpenses` | `GET /api/households/{id}/expenses?month=YYYY-MM` | `200 {expenses}` | Current members (all live expenses); former members (only expenses they have a share in). Archived households stay readable |
| `getApiHouseholdsIdExpensesExpenseid` | `GET /api/households/{id}/expenses/{expenseId}` | `200 {expense}` | As above |
| `postApiHouseholdsIdExpenses` | `POST /api/households/{id}/expenses` | `201 {expense}` | Current members of an unarchived household |
| `putApiHouseholdsIdExpensesExpenseid` | `PUT /api/households/{id}/expenses/{expenseId}` | `200 {expense}` | Current members; a move needs membership of both households |
| `deleteApiHouseholdsIdExpensesExpenseid` | `DELETE /api/households/{id}/expenses/{expenseId}` with `{revision}` | `200 {ok:true}` | Current members |
| `postApiHouseholdExpensePayment` | `POST /api/households/{id}/expenses/{expenseId}/payments` with `{fromUserId, revision}` | `201 {expense}` | The debtor, or the payer on the debtor's behalf |
| `getApiHouseholdsProjection` | `GET /api/households/projection?month=YYYY-MM` or `?year=YYYY` | `200 {transactions, scheduled}` | Any signed-in user (their own shares only) |

An expense is `{id, householdId, title, totalCents, date, payerUserId, splitMode, splits, payments, paymentsClosed, category, note, accountId?, receiptId?, receipt?, revision, createdBy, createdAt, updatedBy, updatedAt, recurringId?, originalAmount?, originalCurrency?, rate?, rateStatus?, rateDate?, home?}` ([several currencies](#several-currencies)). Instants are Unix milliseconds. `splits` are `{userId, amountCents}` ordered by member id; `payments` are `{fromUserId, amountCents, createdAt, createdBy}` ordered by time, then debtor; `paymentsClosed` is true once the expense's month has a monthly reimbursement. Lists are ordered by date, then creation, newest first (then id).

Query parameters follow Express: an empty or repeated `month`/`year` is treated as absent.

## Validation and check order

Request bodies: `title` trimmed 1–100, `totalCents` 1–99,999,999,999, `date` a real day 2000-01-01..2100-12-31, `payerUserId`, `splitMode` `equal`/`exact`/`percent`, optional `allocations` (at most 100; each `{userId, amountCents ≥ 0}` or `{userId, percentBasisPoints 0–10000}` — the amount shape is tried first), `category {name trimmed 1–50, icon ≤ 80, color #RRGGBB}`, `note` ≤ 1000 (default empty), optional `accountId`, `receiptId`, `timezoneOffsetMinutes` (−840..720), and the foreign-amount fields `originalAmount`, `originalCurrency`, `rate`, `rateStatus`, `rateDate` ([several currencies](#several-currencies)). Unknown keys are ignored, optional fields may be absent but never `null`, numbers must be JavaScript safe integers. A schema failure is `400 Invalid household data.`; malformed JSON is `400 Invalid JSON.`.

| Operation | Checks in order |
| --- | --- |
| List / read | any membership (`404 Household not found.`) → list: `month` matches `YYYY-MM` (`400 Invalid household data.`) → read: live expense visible to the caller (`404 Expense not found.`) |
| Create | current member, unarchived (`404 Household not found.`) → body (`400`) → foreign amount against the household's currency (`400 Invalid household data.`) → payer eligible on the date (`400 The payer must be a current household member.`) → account (`403 Only the payer can attach a payment account.` / `400 Payment account not found.`) → receipt (`400 Receipt is not available to this household.`) → split (below) |
| Update | current member (`404`) → body (`400`) → destination membership when moving (`404 Household not found.`) → live expense (`404 Expense not found.`) → revision (`409 Expense changed. Refresh and try again.`) → paid expense keeps payer, total, month and household (`409 Paid expenses cannot change payer, total, month or household.`) → destination currency (`400 The destination must use the same currency.`) → foreign amount against the household's currency (`400 Invalid household data.`) → payer eligible (unpaid only) → account → receipt (when it changes or the expense stays) → split → paid shares unchanged (`409 Paid expenses cannot change share allocations.`) |
| Delete | current member (`404`) → `{revision}` (`400`) → live expense (`404`) → revision (`409`) → no payments (`409 Paid expenses cannot be deleted.`) |
| Payment | body `{fromUserId, revision}` (`400`, checked **before** access) → current member (`404`) → live expense (`404 Expense not found.`) → caller is debtor or payer (`403 Only the debtor or expense payer can record this payment.`) → debtor is not the payer (`400 The payer cannot pay their own share.`) → debtor and payer are current members (`404 Household not found.`) → revision (`409`) → month not closed (`409 This month already has monthly reimbursements. Settle the remaining monthly balance instead.`) → share not already paid (`409 This share is already paid.`) → positive share (`400 Choose a member with a positive share.`) |
| Projection | `month` matches `YYYY-MM` (`400 Invalid household data.`) → `year` matches `YYYY` (`400 Invalid year.`) |

Split checks (`ExpenseSplit`): eligible members are distinct and non-empty (`400 Select distinct members.`); equal splits ignore `allocations`; exact and percentage splits need exactly one allocation per eligible member (`400 Provide one split for every eligible member.`) of the right shape (`400 Exact splits need amounts.` / `400 Percentage splits need percentages.`); any calculation failure, including shares that do not add up, is `400 Split shares must add up to the expense total.`

## Split and remainder rules

Integer cents only; no floating point anywhere (`HouseholdSplits`, a port of `calculateHouseholdSplits`).

- **Equal:** members sorted by id (ordinal); each gets `floor(total / n)`; the `total mod n` remainder cents go one each to the lexically first members. 100.00 among three is 33.34, 33.33, 33.33. One cent among three is 1, 0, 0.
- **Exact:** the given amounts (zero allowed) must add up to the total exactly.
- **Percentage:** basis points (10000 = 100%) must add up to 10000. Each share is `floor(total × points / 10000)`, computed as `(total / 10000) × points + (total mod 10000) × points / 10000` so no intermediate exceeds the total; the cents left over go one each to the members with the largest fractional remainders, ties to the lower id. Shares always add up to the total.
- **Zero shares** are recorded (a member with a zero share still takes part: they see the expense, and it stays in their history after they leave).
- Golden cases live in `contracts/fixtures/shared-splits.json` (and `parity-cases.json` `sharedSplits`); the TypeScript domain tests and the .NET unit tests both consume them.

## Eligible members (historical participant sets)

- **Households:** the members active on the expense date. Each membership period gives a window from its local join day (`joinedOn`, or — for a member who joined without an offset — the join instant shifted by the request's `timezoneOffsetMinutes`, default UTC) up to, but excluding, the UTC day the member left. A member who joined after an expense's date is not in it; a member who left is not in expenses dated on or after their departure day. Rejoining opens a new window.
- **Shared trips:** every current member, whatever the date (bookings often predate the trip and the group).
- **Paid expenses** keep the participants they were paid with: an edit reuses the stored split members, so membership changes cannot rewrite paid shares.
- Splits are snapshots: later membership changes never rewrite an expense, and nobody joining owes anything for earlier expenses.

## Payer privacy

`accountId` is the payer's **private** ledger account. Only the payer can set it (`403` for anyone else) and it must exist in the payer's ledger. It appears only in the payer's own expense views and projection rows; other members never receive it, nor the account's name (which is never stored on shared rows). Another member's edit keeps the payer's account; the payer's own edit without an account clears it. Audit snapshots and push payloads never contain it. Ledger check 4 refuses deleting an account that a live expense or rule links.

## Receipts

A `receiptId` must be the caller's own upload or a receipt a live expense of the same household already shares. When linked, every member who can see the expense receives `receipt {id, name, mime, uri}` (the name is decrypted from the encrypted receipt store; the file is never read here). Moving an expense with an unchanged receipt does not re-check it. Receipt download authorization is MAZ-60.

## Revisions, conflicts and soft deletion

- A new expense has revision 0. Every edit, payment and delete compare-and-increments it (`UPDATE … WHERE revision = @expected`); a stale revision is `409 Expense changed. Refresh and try again.` and changes nothing. The server never retries.
- Edits set `updatedBy`/`updatedAt`. Deletes are soft: `deleted_at` is set, the revision increments, `updated_by` is the deleter and `updated_at` is left unchanged. Splits, payments and history stay; the expense leaves every list, balance and projection.
- A **move** (`targetHouseholdId`) keeps the expense id, needs the same currency and recomputes eligible members in the destination.
- **Paid expenses** (at least one individual payment) cannot change payer, total, month, household or shares and cannot be deleted; title, note, category, receipt, account and day within the month stay editable.

## Individual payments

A payment settles one member's whole share early: it inserts a reimbursement linked to the expense (`expense_id`) from the debtor to the payer for the share amount, in the expense's month, and increments the expense revision. It counts in the month's balance (MAZ-56 settlement) but is never spending, so projections are unchanged. Once the month has a monthly reimbursement ([MAZ-58](settlement.md#settlement-timing)), individual payments are closed for every expense of that month. A unique index on `(expense_id, from_user_id)` backs the already-paid check.

## Personal projection

`GET /api/households/projection` returns the caller's shares of shared expenses as `ProjectedExpense` rows, to show beside the private ledger (`ledgerWithHouseholds`). It never writes.

- **transactions:** one row per live expense in which the caller has a share, in any household they have ever joined (archived included): `{id, householdId, householdName, householdCurrency, title, date, totalCents, shareCents, payerUserId, category, note, receipt?, accountId?, recurringId?, originalAmount?, originalCurrency?, rate?, rateStatus?, rateDate?, home?}`. `month` filters to that month, `year` to that year, neither returns everything; newest first. `recurringId` (MAZ-139) is the shared rule that recorded the occurrence, omitted for a one-off expense; recorded ids are random, so clients need it to match a recorded occurrence to a cached preview (same household, `recurringId` and `date`; the runner records the occurrence on its own date). Search results reuse the same row and carry it too. Servers before MAZ-139 omitted it.
- **scheduled** (month only, otherwise `[]`): previews of the occurrences active shared rules would record in that month, for households the caller currently belongs to (not archived). Each occurrence uses the members active on its date: the rule's stored exact/percentage split while exactly the same members are active, otherwise an equal split; the payer must be active. Dates already recorded by the rule, including soft-deleted occurrences, are consumed and never previewed. Rows carry `scheduled: true`, `recurringId` and id `ruleId:date`, and `home` like recorded rows (rules have no foreign amount). Rule writes and the runner that records occurrences are [MAZ-59](shared-recurrence.md); a recorded occurrence consumes its date, so it replaces its preview.
- **No double counting:** shared rows are never copied into the personal ledger and the personal ledger is not included here; each expense appears once per viewer (membership is an `EXISTS`, so a member with several periods is not counted twice); payments and reimbursements never appear as spending; recorded occurrences replace their previews. A client that still holds an older month response drops its preview when a recorded row has the same household, `recurringId` and `date`.
- **Visibility:** only rows with the caller's own share; former members keep exactly their own history and lose scheduled previews; outsiders get `{transactions: [], scheduled: []}`. `accountId` only for the payer.

## Several currencies

Contract 2.6.0 (MAZ-151 phase 2). A household's currency (any listed ISO 4217 code, [households](households.md#several-currencies)) is the one its balances and settle-up use; `totalCents`, `splits`, payments and reimbursements are always integer minor units of it. Code: `Domain/Households/SharedCurrency` (ports of `sharedExpenseCurrencyProblem`, `memberAmounts` and `settleIn` in `apps/web/src/domain/households.ts`, golden cases in `contracts/fixtures/shared-currency.json`, `UnitTests/Contracts/SharedCurrencyFixtureTests`), `Application/Households/HomeAmounts`. Tests: `IntegrationTests/Controllers/SharedCurrencyTests`.

- **Paid in another currency.** An expense may carry `originalAmount` (minor units of `originalCurrency`), `originalCurrency` (never the household's), `rate` (household units per unit, canonical), `rateStatus` (`published`, `provisional`, `edited`) and `rateDate` (absent when edited), the personal entry rules ([ledger](ledger.md#entries-in-several-currencies)) with the household's currency as home: the four come together, and `totalCents` must equal `originalAmount` converted at `rate`, rounded once, half up. Any other set is `400 Invalid household data.` Splits (exact allocations included) are in the household's currency. Clients pick the rate from [GET /api/rates](exchange-rates.md) for the expense date, or the person edits it. The fields are stored on `household_expenses` (nullable `original_amount`, `original_currency`, `rate`, `rate_status`, `rate_date`, with the same check constraints as `ledger_entries`), returned on `Expense` and `ProjectedExpense`, and kept in audit snapshots. An edit replaces them (an edit without them clears them). Balances never move later: each expense counts at its own date's rate.
- **Recurring rules** stay in the household's currency: a rule body with any foreign-amount key is `400 Invalid household data.`
- **Each member in their own currency (`home`).** `Expense` (list, read, create, update, payment and the month recap) and `ProjectedExpense` (recorded and scheduled rows) carry `home` `{currency, totalCents, shareCents, rate?, rateStatus?, rateDate?}` for the viewer, computed on read and never stored (`memberAmounts`): what was paid (`originalAmount`, or `totalCents` when paid in the household's currency) converted to the viewer's ledger currency at the rate for the expense's date, rounded once, half up; the share is the viewer's split (0 without one) carried to that total, half up, so a whole share stays whole. The rate is home units per unit of what was paid, from the cached ECB rates with the [GET /api/rates](exchange-rates.md) rules: the latest publication on or before the date (`published`), or after the latest publication the latest (`provisional`), as a 6-significant-digit cross rate of the per-euro quotes. Paid in the viewer's currency, the amount is exact and `rate`, `rateStatus` and `rateDate` are absent. `home` is omitted when the household is in the viewer's currency, and when a rate is needed but none is known (rates turned off, nothing cached, a date before the first publication or a currency the ECB doesn't quote): clients then leave the row out of home totals. Rates are read after the expense transaction, so they never hold its locks.
- **Settle in another currency** (`settleIn`) is display only, on the clients: balances and suggested payments converted at today's rate. Recording a reimbursement still records the household-currency amount; monthly balances are unchanged.
- **Moves** still need the destination to use the same currency (`400 The destination must use the same currency.`).
- **Older clients** (before 2.6.0) ignore the new fields: they see household-currency amounts, and skip rows from households in another currency than their ledger, as before.
- **Search and export** (contract 2.7.0). Shared search results (`SearchItem.entry`) carry `home` too, computed the same way after the search snapshot, with the viewer's ledger currency read in that snapshot. The entries CSV fills `Original amount`, `Original currency` and `Exchange rate` for a shared expense paid in another currency than its household's (its `Amount` and `Your share` stay in the household's currency, the `Currency` column), and writes every amount with its currency's decimals.

### Provisional rates

Contract 2.7.0 (MAZ-151 phase 3). The person's rule is that an entry dated after the latest rate publication uses the latest rate provisionally and gets the published rate once it is out. The apps do that for personal entries on sync (`reconvertEntry`). A shared expense stores the rate its creator's client sent, and its balances use it, so the server finalises it instead, once, for every member at the same time. Code: `Application/Households/SharedRateFinalizer`, `Domain/Households/SharedCurrency.Reconvert`. Tests: `UnitTests/Households/SharedCurrencyReconvertTests`, `IntegrationTests/Controllers/SharedRateFinalizerTests`.

- **When.** After every rates refresh ([exchange rates](exchange-rates.md#provisional-shared-expenses)), whether or not it fetched anything new. A pass reads, without locks, the live expenses with `rateStatus` `provisional` dated on or before the latest stored publication, in unarchived households, 200 at a time by id. For each it looks up the published rate for the expense's date with the [GET /api/rates](exchange-rates.md) rules (household units per unit of `originalCurrency`, a 6-significant-digit cross rate of the per-euro quotes). A currency the ECB doesn't quote, or a date before the first publication, is left for a later pass. With rates turned off (`ExchangeRates__Enabled=false`) nothing runs, and expenses keep the rate they were saved with.
- **How.** Each expense in its own write transaction, with the lock order above: the household row, then the expense's revision compare-and-increment. Under the lock the expense is read again, and nothing changes unless it is still live, still `provisional`, with the same date, original currency and household currency the pass looked up. Then `totalCents` becomes `originalAmount` converted at the published rate (rounded once, half up), `rate`, `rateStatus` (`published`) and `rateDate` are replaced, and the splits are computed again: an equal split is divided again among the same members (the remainder one unit each to the first ids), and an exact or percentage split keeps each share's proportion of the old total (floor shares, the units left over one each to the largest remainders, ties to the lower id: the percentage rule's remainder, with the old shares as weights, since the percentages themselves aren't stored). An unchanged total keeps its splits. The revision goes up, `updated_at` is now and `updated_by` stays who last saved it. The search document is rewritten and an `expense.rate_published` audit row (before and after) is written. The audit needs a user, and there is no system user: the actor is the member who last saved the expense, whose client sent the rate. No push is sent, as for no other change nobody made; each member sees the new amounts the next time they load the household.
- **Settled amounts never move.** An expense with an individual payment recorded against it, in a month with a monthly reimbursement (`paymentsClosed`), or in a shared trip with any reimbursement that isn't an individual payment (a settled trip, whichever month it was recorded in) keeps its provisional rate, total and splits. It stays `provisional` rather than being marked `published` at its stored rate, because its rate isn't the published one, and `published` with a `rateDate` would say it was. Members' `home` amounts follow the published rate anyway, since they are computed on read. A conversion no expense may hold (rounding to nothing, or above the maximum) is kept the same way.
- **Edits.** A rate the person typed is `edited` and is never replaced. An edit and the finaliser serialize on the household lock: an edit that commits first is finalised afterwards if it is still provisional (by the same pass, which reads it again under the lock, or the next); a finalisation that commits first makes an edit holding the old revision fail with `409 Expense changed. Refresh and try again.`, as for any concurrent edit, and the client reloads and asks again. Any number of API processes may run the pass: the revision compare-and-increment makes one of them win and the others change nothing.
- **Older clients** see an expense that changed: a new revision, total, splits and rate, and an `expense.rate_published` history row that clients before 2.7.0 show as "`<member>`: expense.rate_published".

## Transactions, locking and concurrency

Every write runs in one READ COMMITTED transaction (`PostgresSharedExpenseRepository.WriteAsync`); a failure, cancellation or timeout rolls back everything, including audit and outbox rows. Reads use one REPEATABLE READ snapshot. Lock order (as [documented](postgresql.md#concurrency-and-transactions)):

1. **Household rows first** — the same lock membership writers take (MAZ-56). A move locks both households in ascending id order. Membership and access are re-checked under the lock, so an edit and a leave, removal or archive of the same household serialize: settlement checks always see the splits they are based on, and an edit never commits into an archived household.
2. **The payer's `ledgers` row** when an account is validated (`LockLedgerAccountAsync`). `PUT /api/ledger` compare-and-increments the same row before checking linked accounts, so a concurrent account deletion either commits first (the expense then fails `400 Payment account not found.`) or waits and then fails ledger check 4.
3. **The expense row** via the revision compare-and-increment, then splits and reimbursements.

Ledger saves never lock households, so these writers cannot deadlock with each other or with ledger saves. Row locks use EF `ExecuteUpdate`; no raw SQL is added. Verified with real PostgreSQL: concurrent edits of one revision (exactly one wins, the other gets 409), concurrent deletes (one wins, the other gets 404), edit against delete, edit against a member leaving (never a former member with an unsettled share), edit against archive (never an unsettled archived household) and create against ledger account deletion (never a link to a missing account).

## Audit and outbox

Each write records its audit row in the same transaction, with `expense_id`: `expense.created` (after: expense view), `expense.updated` (before/after), `expense.deleted` (before), `expense.moved` in the source household (before) plus `expense.created` in the destination (after), `expense.rate_published` when the server replaces a provisional rate (before/after, no push; [provisional rates](#provisional-rates)), and `reimbursement.created` for payments (after: `{id, householdId, month, fromUserId, toUserId, amountCents, createdBy, createdAt, expenseId}`). Snapshots never include the payer's `accountId` or the receipt's encrypted filename. Created, updated and payment events also insert one `push_outbox` row per other current member (`{householdId, month, expenseId, eventId}`); delivery is [push](push.md). The audit endpoint is MAZ-58 ([settlement](settlement.md#audit-history)).

## Search (MAZ-121)

MAZ-121: create, update/move and delete call `IndexExpenseAsync` **inside these transactions, before commit**, which writes (or removes) the expense's `search_documents` row: title/note/category texts for every member and, separately, the text with the payer's account name, matched only for the payer. Visibility is not stored: each search applies the household-view rule (current member, or a share) to periods and splits in SQL, so membership changes need no write. Embeddings never include the account name ([search](search.md#implementation-maz-121)).

## Behavior notes

- **Former-member projections.** For a household the caller has left, the projection returns only the caller's own shares.
- **Percentage tie-break.** Equal leftovers go to the lower id by ordinal comparison.
- **Audit snapshots** omit `receipt.name`, because receipt filenames are encrypted at rest. `receiptId` and `receipt.{id, mime, uri}` remain; client change history uses only `receiptId`.
- **Ordering ties.** Expenses with the same date and creation instant are ordered by id; projection rows are ordered by date, creation, id.
- **Concurrency.** PostgreSQL serializes writes per household (both households for a move) and per payer ledger.
- **Stored text.** Strings containing NUL or unpaired UTF-16 surrogates are invalid (`400 Invalid household data.`); such route ids match nothing (`404`).
- **Receipt URI** escapes the id (`/api/receipts/{id}`).
- **Corrupt rules.** A stored exact/percentage rule without allocations, or whose allocations no longer add up, previews and records as an equal split.
