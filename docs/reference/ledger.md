# Personal ledger sync (MAZ-55)

The .NET API serves `GET /api/ledger` (`getApiLedger`) and `PUT /api/ledger` (`putApiLedger`) with the wire contract in `contracts/openapi.json`: the `{revision, ledger}` envelope, validation rules, messages, status codes and 409 semantics. The TypeScript reference for the validation is `apps/web/src/validation/ledger.ts`. Storage is the typed PostgreSQL schema, not a JSON document.

Code: `Domain/Ledgers/LedgerReader` (schema and refinements), `Application/Ledgers/LedgerService` (cross-aggregate checks and conflict), `Persistence/Repositories/PostgresLedgerRepository` (transaction), `Api/Controllers/LedgerController`. Tests: `UnitTests/Ledgers/LedgerReaderTests` (ports of the zod schema cases) and `IntegrationTests/Controllers/LedgerTests` (real HTTP and PostgreSQL, including `contracts/fixtures/http-journey.json`).

## Wire format

Both operations return `{revision, ledger}`. `PUT` takes the same envelope: the whole ledger plus the revision it was based on. Both are session-protected (cookie or bearer) and scoped to the session's user.

- **Version.** Responses are always `version: 4` with `currency`, `accounts`, `trips`, `categories`, `transactions` and `recurring`, in that key order. Entry keys follow `id, title, kind, total, share, participants, categoryId, accountId, tripId, date, note, receipt, recurringId, originalAmount, originalCurrency, rate, rateStatus, rateDate`; rules follow `id, title, kind, total, share, participants, categoryId, accountId, date, note, originalAmount, originalCurrency, rate, frequency, nextDate, anchorDay, active`.
- **Optional fields** (`participants`, `accountId`, `tripId`, `receipt`, `recurringId`, `sharedHouseholdId`, and the foreign-amount fields `originalAmount`, `originalCurrency`, `rate`, `rateStatus`, `rateDate`) are omitted when absent. They are never written as JSON `null`, and a request that sends `null` for one is invalid (zod `optional()` semantics).
- **Money** is integer cents in a JSON number: `total` 1..99,999,999,999, `share` 0..`total`. Any JSON number that is a JavaScript safe integer is accepted (`1200.0` and `1.2e3` are 1200, as with `JSON.parse`); fractions, strings and non-finite values are invalid. No floating-point arithmetic is applied.
- **Dates** are calendar dates without time zones: strict `YYYY-MM-DD` with ASCII digits, a real day, 2000-01-01 through 2100-12-31. They are stored as PostgreSQL `date` and written back unchanged.
- **Revision** is a JSON integer, 0..2^53−1 (`Number.MAX_SAFE_INTEGER`). For example 9007199254740990 is read and incremented exactly.
- **Strings** keep their exact text; lengths count UTF-16 code units like JavaScript. Account and trip names are trimmed with JavaScript `trim()` whitespace rules, other strings are not trimmed. Unknown keys are ignored and, for duplicate JSON keys, the last value wins.
- **Compression (MAZ-186).** Both responses are sent with Brotli or gzip when the request's `Accept-Encoding` allows it (`Vary: Accept-Encoding`), and uncompressed otherwise. Requests are never compressed. No other API route compresses its responses, because of BREACH ([deployment](../self-hosting/deployment.md#reverse-proxy-and-tls)). Code: `Api/Middleware/LedgerResponseCompression`. Tests: `IntegrationTests/Http/CompressionTests`.
- **Receipts.** An entry's `receipt` is `{id, name, mime, uri}`. Only `id` is stored on the entry. Responses (GET and PUT) serve `name` and `mime` from the uploaded receipt row (the encrypted filename is opened, never the file) and `uri` as `/api/receipts/{id}`, the value the upload returned. Client-sent name/MIME/URI text is validated for length and then ignored.

## Version

Writes must be `version: 4` and include every list (`accounts`, `trips`, `categories`, `transactions`, `recurring`). Any other version (1–3, 0, 5, `"4"`) or a missing list is `Invalid ledger data.` Storage only holds v4.

## Validation and errors

Errors use the `{error: string}` envelope. All schema/refinement failures share one message.

| Order | Condition | Status | Message |
| --- | --- | --- | --- |
| 1 | Malformed JSON, or a top-level JSON scalar | 400 | `Invalid JSON.` |
| 2 | Not `application/json`, empty body, or any schema/refinement failure below | 400 | `Invalid ledger data.` |
| 3 | Removed in contract 2.6.0 (MAZ-151 phase 2): a ledger may use another currency than the member's households; servers before 2.6.0 refused it with `Your ledger currency must match your active households.` (`ledger.currency_mismatch`, no longer sent) | | |
| 4 | A payment account is removed while a live household expense or a household rule paid by this user references it | 400 | `Remove household expense links before deleting this payment account.` |
| 5 | An entry references a receipt the user does not own (another user's or nonexistent) | 400 | `Receipt does not belong to this account.` |
| 6 | A trip's `sharedHouseholdId` names no household | 400 | `Invalid ledger data.` |
| 7 | The revision is stale | 409 | `Your data changed on another device. Please refresh and try again.` |

Schema and refinements: ids 1–100 characters and unique per list; currency CAD/USD/EUR/GBP; account type bank/credit/cash/other; category name 1–50, icon ≤80, color `#RRGGBB`, kind income/expense/investment; account names 1–50 and trip names 1–80 after trimming; a trip's optional `currency` (contract 2.6.0) is any listed currency code; entry title 1–100, note ≤1000; receipt name ≤255, MIME ≤100, URI ≤500; rule frequency weekly/monthly/yearly, anchor day 1–31, `active` boolean; at most 300 accounts, trips and categories, 100,000 transactions and 1,000 rules; `dismissedSuggestions` (contract 2.3.0), when set, at most 500 unique strings of 1–200 characters. Each entry and rule must reference an existing account (when set) and a category of the same kind; `share` ≤ `total`, and income/investment entries cannot be split. `participants` (contract 2.2.0), when set, is an integer 2–100 on an expense entry or rule only. Only expense transactions can have a trip, which must exist; rules cannot have a trip. An entry paid in another currency (contract 2.4.0, MAZ-151; see [Entries in several currencies](#entries-in-several-currencies)) carries `originalAmount`, `originalCurrency`, `rate` and `rateStatus` together, plus `rateDate` unless the rate is edited; `total` must equal the converted amount. A rule in another currency (contract 2.8.0) carries `originalAmount`, `originalCurrency` and `rate` together, with `total` their conversion; a rule never carries `rateStatus` or `rateDate`. A trip cannot end before it starts. Other status codes come from the shared boundary: 401 without a session, 403 for an untrusted origin on PUT, 413 above the body limit (20 MiB by default).

Checks 4–7 run inside the saving transaction (below), and run even when the revision is stale, so a stale write that also violates a rule reports the rule.

## Entries in several currencies

Contract 2.4.0 (MAZ-151). The ledger's `currency` is the **home currency**: every total (Insights, Left to spend, budgets, recaps) adds up `total` and `share`, which are always home amounts in its minor units. A transaction paid in another currency also stores what was paid and how it was converted:

| Field | Meaning |
| --- | --- |
| `originalAmount` | The amount paid, in integer minor units of `originalCurrency` (JPY has none, KWD has three; [currency.json](../../contracts/fixtures/currency.json) lists every currency). |
| `originalCurrency` | A circulating ISO 4217 code, never the home currency. |
| `rate` | Home units per one unit of `originalCurrency`, as a canonical decimal string (`"1.4612"`): at most 9 integer and 8 fraction digits, no trailing fraction zeros, greater than zero. |
| `rateStatus` | `published`: the reference rate for the entry's date. `provisional`: the latest known rate, for an entry dated after the latest publication or made offline. `edited`: a rate the person entered or changed. |
| `rateDate` | The publication the rate comes from; absent for an edited rate. |

Rules (reference: `apps/web/src/domain/currency.ts`, golden cases in `contracts/fixtures/currency.json`, the same in Swift and C#):

- **Rounding.** `total` is `originalAmount × rate`, rounded once, half up, to the home currency's minor units; the server rejects any other `total`. A split share is computed from that rounded total with the existing rules (`$373.25` over 4 is `$93.31`). A split by amount is typed in the entry's currency and converted at the same rate.
- **Which rate.** The latest publication on or before the entry's date, so weekends and holidays use the last business day. A date after the latest publication takes the latest rate as `provisional`. The server's rates come from [GET /api/rates](exchange-rates.md).
- **Provisional rates are replaced** by the clients on a later sync, with the published rate for the entry's date; the total is converted again and the share follows it (a whole share stays whole, an equal split is divided again, any other share keeps its proportion). Changing an entry's date or currency looks the rate up again. An `edited` rate is never replaced.
- **Merging.** In the three-way offline merge, a foreign entry's amounts (`total`, `share`, `participants` and the five fields above) are one group: when this device changed any of them, all of them come from this device, so the total always matches its rate.
- **Older clients** see the home amounts and drop the five fields when they save.
- **Rules in another currency** (contract 2.8.0). A personal recurring rule may carry `originalAmount`, `originalCurrency` and `rate`, all three or none (`foreignRuleProblem`): the currency is a listed code other than the home currency, the rate canonical, and `total` the conversion at that rate, rounded as above; `share` ≤ `total` as for any rule. A rule never carries `rateStatus` or `rateDate` (the server refuses them, even `null`). The server stores the rule as sent and never materializes it. The clients record each due entry in that currency at the last rate used for it in the ledger (the latest-dated entry in that currency), else the rule's rate, marked `provisional`, so a later sync replaces it with the published rate for the entry's date; its share follows the rule's as when a rate changes. Servers before 2.8.0 refuse such a rule (`400 Invalid ledger data.`), so deploy the API first; clients before 2.8.0 keep the rule's home amounts and record its entries in the home currency. Stored in the nullable `original_amount`, `original_currency` and `rate` columns of `ledger_recurring` (migration `AddRecurringCurrencies`). Golden cases: the `recurring rule …` ledgers and `recurringRules` in `contracts/fixtures/currency.json`.
- **Any home currency** (contract 2.7.0, MAZ-151 phase 3). `currency` is any listed code (`homeCurrencies` is the whole currency list; before 2.7.0, CAD, USD, EUR or GBP), so a ledger may be kept in yen (no minor units) or dinars (three). Every home amount (`total`, `share`, recurring rules, budgets, reports, the CSV) is in its minor units, and the apps type and show them with its decimals. It still changes only while the ledger has no entries or recurring rules, as before. A client before 2.7.0 can't read a ledger in another currency than the four. Stored in `ledgers.currency` (`ck_ledgers_currency`: any three-letter code; the API checks it against the list).
- **Trip currency** (contract 2.6.0, MAZ-151 phase 2). A personal trip may carry `currency`, any listed code (`isCurrency`; unknown or lower-case codes are invalid): the default currency for its new entries. It changes no amount; entries still store home totals with their own foreign-amount fields. A shared trip uses its household's currency instead. Clients before 2.6.0 drop it when they save; servers before 2.6.0 refuse a ledger that carries it. Stored in `ledger_trips.currency`.
- **Households in other currencies** (contract 2.6.0). A member's ledger no longer has to use their households' currency (check 3 is gone): shared expenses stay in the household's currency and each member sees them in their own ([shared expenses](shared-expenses.md#several-currencies)).

## Atomicity, isolation and conflicts

`PostgresLedgerRepository.TrySaveAsync` runs one READ COMMITTED transaction:

1. Compare-and-increment: `UPDATE ledgers SET revision = revision + 1, currency = … WHERE user_id = @u AND revision = @expected` (EF `ExecuteUpdate`). A matching row is locked until commit.
2. Read the facts for checks 3–6 (household currencies, linked accounts, owned receipt ids, existing household ids). With the row locked, these reads see every write committed before the lock.
3. Run the checks; a failure rolls back the transaction, including the revision.
4. If the revision did not match, return a conflict (409) without changing anything.
5. Apply a keyed diff to accounts, categories, trips, rules and entries (insert new ids, update changed rows, delete missing ids); EF orders statements so foreign keys hold. Commit.

Concurrent writers on the same revision serialize on the row lock: the first commits, the others re-evaluate the predicate after it commits, update nothing and receive 409. A 409, a validation failure, a cancelled request or a timeout leaves the ledger and its revision unchanged; only a committed response acknowledges a save. Writers always lock the ledger row before child rows, so ledger saves cannot deadlock with each other. Household writers that validate against a member's ledger (MAZ-56/57: currency on join, account links on expenses) must lock that `ledgers` row in the same way to keep these checks race-free. MAZ-56 household creation and joins do (see [households](households.md#transactions-locking-and-concurrency)), so a concurrent currency change and join never both succeed.

**Retry rules.** The server never retries a save. On 409 the client re-reads (`GET`), re-applies its pending change to the fresh snapshot and retries with the new revision (the current client merges keyed changes and retries up to four times). Retrying a 4xx validation failure with the same body is pointless; a 5xx or 503 means "not saved".

## Personal versus shared sync guarantees

- **Personal ledger: client-owned, whole-document, optimistic.** The server stores exactly the validated document; it does not materialize personal recurrence, merge, or reorder by meaning. Clients materialize due occurrences themselves (entry id `{rule}:{date}`, `recurringId`) and advance `nextDate` in the same write, and they merge durable pending offline edits by id against the latest snapshot (`apps/web/src/domain/merge.ts`). Independent edits survive because the loser of a race re-reads and re-applies; the server guarantees only that no write is based on a stale revision.
- **Shared households** (MAZ-56–59) are server-owned per entity with their own revisions, server-side recurrence and audit. A personal save never changes shared rows; it only reads them for checks 5–8. Shared rows are never copied into the personal document.

## Storage mapping and read order

`ledgers` holds currency and revision; children are keyed `(user_id, id)` in `ledger_accounts`, `ledger_categories`, `ledger_trips`, `ledger_recurring` and `ledger_entries` (rule `date` is `start_date`). Ids are scoped per user, so two users can both have an account `visa`. Foreign keys make cross-user references impossible: entries can only name the owner's categories, accounts, trips and receipts.

The typed schema has no position column (MAZ-52 decision). Reads return accounts, trips, categories and rules ordered by id and entries by date descending, then id. PUT responses echo the request's order. Clients must not depend on list order.

## Behavior notes

- A trip's `sharedHouseholdId` must name an existing household (check 6) because it is a foreign key.
- Strings containing NUL or unpaired UTF-16 surrogates are invalid because PostgreSQL text cannot hold them.
- A write at revision 9007199254740991 is invalid: its successor is not a safe integer and exceeds the column bound.
- Receipt name/MIME/URI come from the receipt row instead of echoing client text; list order on read follows the rules above.
- `GET` requires the receipt store settings (`Receipts__Root`, `Receipts__MasterKey`) to open filenames, so the HTTP host validates them at startup.

## Search seam (MAZ-121)

MAZ-121 implements the seam: `TrySaveAsync` stages the personal `search_documents` rows (normalized title/document texts, embedding source) with the entry diff and saves them in the same transaction, then rewrites the payer's account text in their shared-expense documents, so search never diverges from the committed revision. Category and account renames rewrite every affected document; a rejected or conflicting save changes nothing. Embeddings follow through the outbox ([search](search.md#implementation-maz-121)).

## Sync cost baseline (MAZ-186)

What whole-document sync costs today (payload sizes, server time and the web client's sync pass for 2,000 and 50,000 entries), with the script to measure it again: [ledger sync baseline](ledger-sync-baseline.md). The change-based sync it was measured for is recorded and deferred in [ADR 005](architecture.md#adr-005-change-based-personal-ledger-sync-deferred).
