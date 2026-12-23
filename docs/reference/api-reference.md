# Penny API reference

[OpenAPI 3.1](../../contracts/openapi.json) describes every operation the .NET API serves and the iOS and web clients call; paths, envelopes, messages and status codes change only together with every client. The feature documents linked below hold the detailed rules.

## Transport, identity and errors

- Base path `/api`. Health/info, register/login and OIDC discovery/start/complete precede authentication. Candidate-server verification calls info with credentials omitted and redirects rejected; the native client accepts `{name:"penny",version:<nonempty string>}`. Web uses its hosting origin.
- Web uses `penny_session`, a 64 lowercase hex token in an HttpOnly, SameSite=Lax `/api` cookie, max age 30 days; Secure follows deployment settings. Native uses `Authorization: Bearer <token>`. A syntactically valid bearer takes precedence over cookies (including expired bearers); malformed bearers fall back to a valid cookie. Storage holds SHA-256 token hashes; logout revokes one session and its devices.
- Configured CORS with credentials, Origin checks on non-GET requests, `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, 20MB JSON and 10MB decoded receipt limits. Keep cookie/proxy/OIDC callback paths when deploying the web bundle and API separately.
- JSON errors are `{error:string, code:string}` ([error codes](#error-codes)). Branch on `code` to tell failures apart, or on status for the class of failure, never on the English text: 400 invalid input, 401 session, 403 origin/permission, 404 absent/private, 409 revision/domain conflict, 413 size, 415 media type (client telemetry only), 429 rate limit, generic 500. Maintenance and search timeouts use 503 with Retry-After and never acknowledge a save. OIDC attempts are expiring and single-use, with server-side PKCE/nonce/issuer verification.
- Clients send no capability/minimum-version signal, and there is no mandatory header or 426. Negotiate future breaking changes explicitly before enforcing them.

## Values and revision units

IDs are opaque strings, not necessarily UUIDs. Calendar dates are real `YYYY-MM-DD` in 2000-01-01..2100-12-31, months `YYYY-MM`, timestamps integer Unix milliseconds. Money uses integer cents up to 99,999,999,999; shared percentages use integer basis points. Real dates and cross-field constraints are validated in services as well as schema patterns. Omitted optional fields and null are distinct. C# and Swift serialization never convert dates to zones or use floating-point currency.

`GET /ledger` returns `{revision,ledger}`; `PUT` sends the same whole-ledger unit and increments the matching revision once. 409 does not change data. Writes must be version 4 with every list (`accounts` and `trips` included). Entry kinds/category references, personal-share constraints, receipt ownership and linked-account deletion rules are enforced (since contract 2.6.0 the ledger currency no longer has to match the member's households). Clients materialize personal recurrence and merge durable pending changes; the server does not. Details: [ledger sync](ledger.md).

Shared expense/rule edits and deletes carry the entity revision; creation begins at zero. Envelopes are lowercase `{household}`, `{expense}`, `{reimbursement}`, `{rule}`. `POST /households/{id}/expenses/{expenseId}/payments` accepts `{fromUserId,revision}` and returns 201 `{expense}` with `payments` and `paymentsClosed`. Optional `targetHouseholdId` moves expenses without changing identity.

`GET /households/projection?month=YYYY-MM` or `year=YYYY` returns `{transactions,scheduled}`. Recorded entries use totalCents/shareCents and carry `recurringId` when a shared rule recorded them (MAZ-139); month-only previews carry scheduled/recurringId and never count as recorded spending. Shared rows stay separate from private ledger entries. Each row names its payer (`payer`: email, display name when set, `deleted` for a deleted account) and says whether the viewer paid (`paidByYou`, MAZ-275). Payer account references are omitted for other viewers; reimbursements record existing payments and never create spending. Former-member history follows server eligibility.

## Operations by area

- **Readiness (MAZ-51).** Public `GET /api/ready`: 200 `{ok:true}` when the API's database login sees exactly the build's applied EF Core migrations, otherwise sanitized 503 `{error:string}` with Retry-After. Liveness and info do not depend on the database.
- **Accounts and sessions (MAZ-53, MAZ-54, MAZ-170).** `register`, `login`, `me`, `logout` and the OIDC operations `getApiAuthOidc` (the configured providers, `{id, label, icon, native}` each; show a button per entry), `postApiAuthOidcStart` (with `provider`; omitted means the first), `postApiAuthOidcComplete`, the provider callback relay `getApiAuthOidcCallback` and `postApiAuthOidcCallback` (a 303 to the app redirect; not called by the apps) and native sign-in `postApiAuthOidcNativeStart` and `postApiAuthOidcNativeComplete` (Sign in with Apple on iOS). `Profile` adds `providerId` and `providerIcon`. Pending OIDC attempts live in PostgreSQL (10-minute lifetime, single use, 1,000-attempt bound). See [authentication](authentication.md).
- **Profiles (MAZ-171).** `getApiProfile`, `patchApiProfile` (`displayName` string or null, `namePromptDismissed: true`), `putApiProfileAvatar` (the raw picture, PNG, JPEG, WebP, HEIC or HEIF up to 10 MiB, re-encoded on the server as a square WebP of at most 512 px with no metadata, through the sandboxed libvips programs receipts use), `deleteApiProfileAvatar`, `postApiAuthPassword` (a signed-in password change: `{currentPassword, newPassword}`, the sign-up rule, rate-limited like sign-in, other sessions revoked and this one kept, 403 for provider accounts; `Profile.passwordChangedAt` records when) and `getApiUsersUserIdAvatar` (only for the person and for current members of a household or trip they are or were in; anyone else gets 404 `Picture not found.`). Names are display only: trimmed, 1–60 UTF-16 units, no control characters. `register` takes an optional `displayName`; `me` adds `userId`, `displayName`, `avatarUrl` and `needsName`; `HouseholdMember` adds `displayName` and `avatarUrl`. A field the account's OIDC provider sends (`name`, or `given_name` with `family_name`, and `picture`) is read only (403) and refreshed at each sign-in; the picture is copied once per URL (https only, 5 seconds, 10 MiB) so no client loads the provider's URL. A provider that sends nothing for a field leaves it to the person. Schema: `users.display_name`, `name_from_provider`, `avatar_from_provider`, `name_prompt_dismissed`, `avatar_version`, `avatar_source_hash`, `password_changed_at`, and `user_avatars` (deleted with the user).
- **Password reset (MAZ-123).** `POST /api/auth/password-reset` (`postApiAuthPasswordReset`) is public, takes `{token, password}` (a 64-lowercase-hex operator-issued code and a 10–256-unit password, schema `PasswordReset`) and returns `200 {ok:true}` without issuing a session. Errors: one generic `400 This reset code is invalid or has expired.`, `400 Enter a password of 10–256 characters.` (the code stays usable), `400 Invalid JSON.`, `403` origin, `413` and `429` from the shared sign-in limit. The request has no email, so it cannot reveal whether an account exists. Codes come from the operator command `reset-password EMAIL` or, when the server sends email, from the reset link; see [password reset](authentication.md#password-reset-maz-123).
- **Email delivery (MAZ-124).** `GET /api/info` adds `emailEnabled` (absent on older servers: treat as `false`). `POST /api/auth/password-reset/request` (`postApiAuthPasswordResetRequest`) is public, takes `{email}` (schema `PasswordResetRequest`) and always answers `202 {ok:true}` for a well-formed address, account or not; `400 Enter a valid email address.`, `404 This server doesn't send email.` while email is off, `403`, `413` and `429` (shared sign-in limit). Invitations by email are creator-only under `/api/households/{id}/email-invites`: list (`200 {items}`, schema `EmailInviteList`), invite (`202`, `{email}`, schema `EmailInvite`), `{inviteId}/resend` (`202`, `409` after a join) and `DELETE {inviteId}` (`200 {ok:true}`); `429 Too many invitation emails today. Try again tomorrow, or share a code instead.` and `404 This server doesn't send email.` as above. `POST /api/households/join` accepts emailed codes, once. See [email delivery](../self-hosting/email.md), [password reset by email](authentication.md#password-reset-by-email-maz-124) and [invitations by email](households.md#invitations-by-email).
- **Email verification (MAZ-172).** `Profile` adds `emailVerified` (required) and `emailVerifiedAt` (Unix ms, omitted while unverified). `POST /api/auth/email-verification` (`postApiAuthEmailVerification`) is public, takes `{token}` (schema `EmailVerificationRequest`) and answers `200 {email}` (schema `EmailVerified`) or one generic `400 This verification link is invalid or has expired.` `POST /api/auth/email-verification/resend` (`postApiAuthEmailVerificationResend`) is signed in and always answers `202 {ok:true}` (`404` while email is off). `POST /api/auth/email` (`postApiAuthEmail`) changes a password account's email with `{email, password}` (schema `EmailChange`) and answers the updated `Profile`; `400`, `403` for provider accounts, `409 Another account already uses this email.` All three share the sign-in rate limit. Nothing is gated on verification. See [email verification](authentication.md#email-verification-maz-172).
- **Account deletion and export (MAZ-152).** `POST /api/account/delete` (`postApiAccountDelete`, schema `AccountDeletion`) takes `{password}` (`{}` for an account that signs in with a provider), is rate-limited like sign-in and answers `200 {ok:true}`, clearing the session cookie and ending every session; `400 Your password is incorrect.`; `409` when a household rule blocks leaving (settle every month first; a creator only once no other member remains), naming the household. The person leaves every household (`member.left` in the history); their shared expenses, splits, payments and shared schedules stay, without their receipts and account names, so the other members' balances don't move. `HouseholdMember` adds `deleted: true` for such a former member: show "Former member", never the placeholder email. Everything else is deleted in one transaction (ledger, receipts and their text, emailed receipts and the receipt address, search documents, sessions, push devices, pending email and push, the picture, the name and the email), then the files; `users` keeps a tombstone row (`deleted_at`). `GET /api/export` (`getApiExport`) answers one ZIP (`profile.json`, the picture, `ledger.json`, `entries.csv`, `households/*.json`, `receipts/*`) written to a temporary file that is deleted when the download ends. `GET /api/export/entries` (`getApiExportEntries`, `month` YYYY-MM or `year` YYYY, else everything) answers the entries CSV: personal entries and the person's share of recorded shared expenses. Backups keep deleted data until they age out: [backups](../self-hosting/operations.md#back-up).
- **Ledger (MAZ-55).** `getApiLedger` and `putApiLedger` over the typed PostgreSQL ledger. The existing-household check, storable strings and the last safe revision are described in [ledger sync](ledger.md).
- **Households (MAZ-56).** `getApiHouseholds`, `postApiHouseholds`, `postApiHouseholdsTrips`, `getApiHouseholdsId`, `patchApiHouseholdsId`, `patchApiHouseholdsIdTrip`, `postApiHouseholdsIdInvites`, `postApiHouseholdsJoin`, `postApiHouseholdsIdLeave`, `deleteApiHouseholdsIdMembersUserid`, `postApiHouseholdsIdArchive`. Archiving revokes invites (an archived household's code is `400 Invite code is invalid or expired.`). See [households](households.md).
- **Shared expenses (MAZ-57).** `getApiHouseholdsIdExpenses`, `postApiHouseholdsIdExpenses`, `getApiHouseholdsIdExpensesExpenseid`, `putApiHouseholdsIdExpensesExpenseid`, `deleteApiHouseholdsIdExpensesExpenseid`, `postApiHouseholdExpensePayment`, `getApiHouseholdsProjection`: integer-cent equal/exact/percentage splits (`contracts/fixtures/shared-splits.json`), date-based participants, payer-only account ids, per-expense revisions, soft deletes, moves, individual share payments and the read-only projection. See [shared expenses](shared-expenses.md).
- **Settlement (MAZ-58).** `getApiHouseholdsIdMonthsMonth`, `postApiHouseholdsIdMonthsMonthReimbursements`, `getApiHouseholdsIdAudit`, and for shared trips `getApiHouseholdsIdTripSettlement` and `postApiHouseholdsIdTripSettlementReimbursements` (contract 2.7.0): per-month balances and suggested transfers, whole-trip balances for a shared trip (`contracts/fixtures/settlement.json`), the UTC month-end cutoff, overdue months, household-locked reimbursements and newest-first audit history, whose snapshots never hold the payer's account or receipt filenames. See [settlement](settlement.md).
- **Shared recurrence (MAZ-59).** `getApiHouseholdsIdRecurring`, `postApiHouseholdsIdRecurring`, `putApiHouseholdsIdRecurringRuleid`, `deleteApiHouseholdsIdRecurringRuleid`, plus a PostgreSQL-leased occurrence runner. Create/update return the stored rule including `anchorDay`. See [shared recurrence](shared-recurrence.md).
- **Receipts (MAZ-60, MAZ-131).** `postApiReceipts` and `getApiReceiptsId` over the encrypted file store: the file as the request body with its type in `Content-Type` and name in an RFC 8187 `Content-Disposition` (contract 2.0.0), 32-hex ids and `/api/receipts/<id>` URLs, 10 MiB file/20 MB request limits, signature checks, `inline; filename*=UTF-8''…` and `default-src 'none'; sandbox` download headers, owner-or-household access. See [receipts](receipts.md).
- **Emailed receipts (MAZ-184, in progress).** `getApiReceiptEmail`, `postApiReceiptEmail` (create or rotate), `patchApiReceiptEmail` (`extend`, `allowedSenders`) and `deleteApiReceiptEmail` manage one live private address per user; GET reports `enabled: false` when `InboundMail__Enabled` is off, and the other operations then answer 404. `postApiInboundMail` and `getApiInboundMailRecipients` are for the Cloudflare Email Worker only: no session, an HMAC signature (`webhookSignature`), not routed by the public web proxy. `getApiReceiptInbox` lists the owner-only receipt inbox (newest first, `status=to_attach|attached`, `before` cursor); `deleteApiReceiptInboxId` discards an item and `postApiReceiptInboxIdDone` finishes a partly attached one, both deleting only files nothing links. Attaching uses the normal entry and shared expense saves with the file's `receiptId`; those saves keep the item's status in step. See [emailed receipts](../plans/email-receipts.md).
- **Push devices (MAZ-61).** `postApiPushDevices` and `deleteApiPushDevices` register APNs device tokens (`provider: "apns"`, `environment` `sandbox` or `production`); a PostgreSQL-leased worker delivers. See [push](push.md).
- **Search v1 (MAZ-121).** Authenticated `POST /api/v1/search/transactions` over personal entries and visible shared expenses: accent- and case-insensitive substring, typo-tolerant and meaning-based (on-server embedding) matching, relevance or date/amount sorting, authorization before count/page, keyset cursors and explicit local pending/offline scope. See [search](search.md).
- **Usage and quotas (MAZ-147).** Authenticated `GET /api/usage` (`getApiUsage`, schema `Usage`, contract 2.10.0): the account's receipt storage and this UTC month's OCR jobs and embeddings, each `{used, limit}` with `limit: null` when the server sets no quota, and `resetsAt`. See [quotas](#quotas-and-sign-up-limits) below.
- **Exchange rates (MAZ-151). Authenticated `GET /api/rates?base=CAD&date=YYYY-MM-DD` (`getApiRates`, schema `ExchangeRates`) answers the cached European Central Bank reference rates for a date in a base currency (`private, max-age=3600`); `400 Invalid exchange rate request.` (`rates.invalid_request`) for an unknown base or an invalid date. `enabled: false` with no rates when the operator turned fetching off. See [exchange rates](exchange-rates.md).

## Participant count

Since contract 2.2.0 a personal expense entry or rule may carry `participants`: how many people split it, the person included, an integer from 2 to 100. The apps set it when you split an expense equally, and Home's Recent says "split N ways" for it (an entry saved before it still reads its count from the total and share when they fit an equal split). It is absent when the entry isn't split or was split by amount or percent, and only expenses may carry it. Materialized occurrences copy it from their rule.

- It is optional, so ledgers written before contract 2.2.0 stay valid and read back unchanged.
- A server before contract 2.2.0 rejects a ledger that carries it (`400 Invalid ledger data.`), so deploy the API before the clients that send it.
- A client before contract 2.2.0 ignores the field when it reads the ledger and drops it when it saves; the entry's `share` is unchanged, only the "split N ways" text is lost.
- Storage: the nullable `participants` column of `ledger_entries` and `ledger_recurring`. The rules and their golden cases (`ledgerParticipants` in `contracts/fixtures/money.json`) are shared by TypeScript, C# and Swift.

## Dismissed suggestions

Since contract 2.3.0 a ledger may carry `dismissedSuggestions`: the recurring suggestions the person dismissed on Recurring, on any device. The apps find suggestions on the device, from the personal ledger (`apps/web/src/domain/suggestions.ts` and `RecurringSuggestions.swift`, kept identical by `contracts/fixtures/recurring-suggestions.json`); the server never analyses the ledger.

- Each item is `{kind}|{key}|{frequency}|{share}`, for example `expense|netflix|monthly|1699`: the suggestion's id and the amount it had when dismissed. A dismissed suggestion comes back when its amount moves by more than 25%.
- At most 500 items, each 1–200 characters, no duplicates, oldest first; the apps keep the newest 500. The server stores the list in order and doesn't read it.
- Offline, the apps merge it as a set union: both sides' dismissals are kept, except one this device undid (golden cases `dismissals:` in `contracts/fixtures/merge-conflicts.json`).
- It is optional, so ledgers written before contract 2.3.0 stay valid and read back unchanged. A server before 2.3.0 rejects a ledger that carries it (`400 Invalid ledger data.`), so deploy the API before the clients that send it. A client before 2.3.0 drops it when it saves, so its dismissed suggestions show again.
- An empty list and no list are stored the same way, so the response leaves the field out when there are none.
- Storage: `ledger_dismissed_suggestions`, one row per item (`value`, keyed with the user, and its `position`), with the length and count limits as check constraints.

## Entries in several currencies

Since contract 2.4.0 (MAZ-151) a personal transaction may carry the amount it was paid in, in any circulating ISO 4217 currency: `originalAmount` (integer minor units of that currency), `originalCurrency`, `rate` (home units per unit, a canonical decimal string), `rateStatus` (`published`, `provisional` or `edited`) and `rateDate` (the publication, absent for an edited rate). `total` and `share` stay home amounts, and `total` must equal `originalAmount × rate` rounded once, half up, to the home currency's minor units. Since contract 2.8.0 a recurring rule may repeat in another currency too ([below](#recurring-rules-in-another-currency)). Rules: [ledger](ledger.md#entries-in-several-currencies); rates: [exchange rates](exchange-rates.md).

- The fields are optional, so ledgers written before contract 2.4.0 stay valid and read back unchanged.
- A server before contract 2.4.0 rejects a ledger that carries them (`400 Invalid ledger data.`), and has no `GET /api/rates`, so deploy the API before the clients that send them.
- A client before contract 2.4.0 ignores the fields when it reads the ledger and drops them when it saves; the entry keeps its home `total` and `share`, so every total is unchanged, only the original amount and its rate are lost.
- Storage: the nullable `original_amount`, `original_currency`, `rate`, `rate_status` and `rate_date` columns of `ledger_entries`; the reference rates in `exchange_rates`. The rules and their golden cases (`contracts/fixtures/currency.json`) are shared by TypeScript, C# and Swift. Search results and the entries CSV (`Original amount`, `Original currency`, `Exchange rate`) carry them too.

## Captured purchases in the Inbox

Since contract 2.5.0 (MAZ-291) the Inbox holds purchases captured on a device (an Apple Pay tap through the Shortcuts Transaction automation) beside emailed receipts. They are private to their owner, need no server setting, and are triaged on any device.

- `postApiPurchaseInbox` stores one capture: `idempotencyKey` (the device's own id for the tap, 1–64 of `A-Z a-z 0-9 . _ : -`), `merchant` (trimmed, 1–100), `amount` (minor units of `currency`, any ISO 4217 code an entry may use), `card` (trimmed, at most 50, or null) and `capturedAt` (Unix milliseconds, from 2020 to a day ahead). 201 with the item; the same key again answers 200 with the stored item and changes nothing, so an offline queue may upload a tap more than once. 409 `purchase_inbox.full` once 1,000 purchases wait in To review.
- `getApiPurchaseInbox` lists `to_review` (default) or `done` (triaged in the last 30 days), newest capture first, 50 per page with `before`/`next`, like the receipt Inbox.
- `postApiPurchaseInboxIdResolve` records how a purchase left To review: `added` (a new entry or shared expense) or `attached` (an entry that already existed) with `entryId` and, for a shared expense, `householdId`; or `discarded`. The entry itself is saved first with the normal ledger save or shared expense save; the ids are references for display only. Resolving a done purchase the same way again answers 200; another way is 409 `purchase_inbox.already_done`. `postApiPurchaseInboxIdReopen` moves it back (Undo).
- `getApiPurchaseInboxCards` and `putApiPurchaseInboxCards` read and replace the card-to-account mapping (at most 50 cards, names unique without case, each to a personal account id). iOS edits it in Settings › Shortcuts; every client reads it to prefill Add.
- A server before contract 2.5.0 answers 404 for these paths; the web Inbox then shows emailed receipts only.
- Storage: `captured_purchases` (the status and outcome kept consistent by a check constraint), its `captured_purchase_sources` (since 2.9.0, below; keyed `(user_id, idempotency_key)`) and `card_accounts`, all deleted with the account. A capture deletes its owner's done items older than 30 days.

### Purchases from notifications, merged

Contract 2.9.0 (MAZ-297). A purchase may also be captured from an iOS notification of Wallet, Wealthsimple or another app, and the same purchase often arrives from two sources a minute apart. The server merges them into one Inbox item that lists every source; the person can split it back.

- `PurchaseCapture` takes the optional `source` (`apple_pay`, `wallet`, `wealthsimple` or `other`; absent or null is `apple_pay`, a tap from an older client) and `sourceApp` (the other app's name: trimmed, at most 30 characters, no control characters, empty is none), which only `other` may carry: with any other source it must be absent or null, else `400 purchase_inbox.invalid_capture`. Unknown fields are still refused.
- `PurchaseInboxItem.sources` lists every capture of the item, oldest `capturedAt` first, at least one: `PurchaseInboxSource` `{idempotencyKey, source, sourceApp, merchant, card, capturedAt}`. Items stored before 2.9.0 read back with one `apple_pay` source made from the item (migration `AddCapturedPurchaseSources`).
- Idempotency: a key already stored for the user, as any source of any item, answers 200 with that item, so a retried upload of a merged key returns the merged item.
- Merge: otherwise the capture joins the owner's To review item with the same `amount` and `currency` and the same merchant ignoring case, captured within 10 minutes of one of its sources (`PurchaseMerging.Window`), with no source of the same kind yet (the same `source`, and for `other` the same `sourceApp` ignoring case), and not produced by a split; the closest in time wins. The same source twice never merges: two purchases of the same amount at the same place stay two items. The merged item keeps the richest details: a merchant in capitals gives way to one that isn't ("Sample Cafe" over "SAMPLE CAFE"), the card is the new one when there was none or when the new source is `wallet` or `apple_pay` (they carry the Wallet card name the card mapping uses), and `capturedAt` is the earliest source's. 201 with the merged item; the 1,000 To review limit never refuses a merge.
- `postApiPurchaseInboxIdSplit` (no body) turns a To review item back into one item per source, answered as `PurchaseInboxSplit` `{items}`, the original first: it keeps its oldest source (its merchant, card and `capturedAt` reset to that source's), and each other source becomes a new To review item with a new id, its own key, merchant, card and `capturedAt`, and the same amount and currency. No item a split produced takes a capture again. A single-source item answers 200 with just itself; a done item is `409 purchase_inbox.already_done`; another user's or an unknown id is 404. A split may take the To review list past 1,000.
- Capture and split lock the owner's `users` row first, so two captures of one purchase arriving at once see each other and merge ([concurrency](postgresql.md#concurrency-and-transactions)).
- Older servers refuse `source` and `sourceApp` (`400 purchase_inbox.invalid_capture`) and send no `sources`; clients read that as no source information (the web shows the item as before). Older clients ignore `sources` and see the merged item's details.
- Storage: `captured_purchase_sources` (primary key `(user_id, idempotency_key)`, its item `purchase_id`, deleted with it) and `captured_purchases.split`.

## Shared expenses in several currencies

Since contract 2.6.0 (MAZ-151 phase 2) households and shared trips may use any circulating ISO 4217 currency (`CurrencyCode`), whatever their members' ledger currencies, and a shared expense may be paid in another currency than its household's. Rules: [shared expenses](shared-expenses.md#several-currencies), [households](households.md#several-currencies).

- `HouseholdInput.currency`, `TripInput.currency`, `Household.currency` and `ProjectedExpense.householdCurrency` are any `CurrencyCode` (before: CAD, USD, EUR or GBP).
- `ExpenseInput`, `ExpenseUpdate`, `Expense` and `ProjectedExpense` carry the optional `originalAmount`, `originalCurrency`, `rate`, `rateStatus` and `rateDate` (the personal entry fields, with the household's currency as home). `totalCents` and the splits stay in the household's currency and `totalCents` must be the conversion. Shared recurring rules refuse them.
- `Expense.home` and `ProjectedExpense.home` (`MemberHomeAmounts`) are the viewer's total and share in their own ledger currency, computed by the server from the cached rates for the expense's date; present only when the household's currency differs from the viewer's and the amount can be converted.
- `HouseholdMember.currency` is a current member's ledger currency. A personal ledger `Trip` may carry `currency` (the default for its new entries).
- The ledger currency no longer has to match the member's households: household create, trip create and join accept any currency, and `PUT /api/ledger` no longer refuses one (`household.currency`, `household.trip_currency` and `ledger.currency_mismatch` are no longer sent).
- Older clients (before 2.6.0) ignore the new fields: they see household-currency amounts, and skip projection rows from households in another currency than their ledger, the same as today. A client before 2.6.0 that edits a foreign expense drops its foreign fields (the household amounts stay). A server before 2.6.0 ignores the foreign fields of an expense and refuses a ledger trip with `currency` (`400 Invalid ledger data.`), so deploy the API before the clients that send them.
- Storage: nullable `original_amount`, `original_currency`, `rate`, `rate_status` and `rate_date` on `household_expenses`, nullable `currency` on `ledger_trips`; `households.currency` accepts any three-letter code (`ck_households_currency`). Golden cases: `contracts/fixtures/shared-currency.json`.

Since contract 2.7.0 a shared trip settles as a whole ([settlement](settlement.md#shared-trips-settle-as-a-whole)):

- `GET /api/households/{id}/trip-settlement` returns `TripSettlement` `{reimbursements, balances, suggestions, overdue}` for the whole trip, and `POST /api/households/{id}/trip-settlement/reimbursements` records a whole-trip suggestion at any time. A household without a trip answers `404 Trip not found.` (`settlement.trip_not_found`).
- On a trip, the month endpoints older apps call use the whole trip: a month recap carries the trip's balances, suggestions and overdue state with no overdue months, and a month reimbursement matches a whole-trip suggestion with no month-end cutoff. `paymentsClosed` is true for every expense of a trip once it has a whole-trip reimbursement. Households are unchanged.

## Any home currency, and server-final shared rates

Contract 2.7.0 (MAZ-151 phase 3).

- `Ledger.currency` is any `CurrencyCode` (before: CAD, USD, EUR or GBP). Every home amount (`total`, `share`, recurring rules, reports) is in that currency's minor units: none for JPY, three for KWD. The rules (`homeCurrencies`, `convertAmount`, `entryAmounts`) and their golden cases are `contracts/fixtures/currency.json`. Storage: `ck_ledgers_currency` accepts any three-letter code (migration `AllowAnyHomeCurrency`); the API checks it against the list. A client before 2.7.0 can't read a ledger in another currency than the four (its `Ledger.currency` enum), so a person who picks one should update every app first; nothing changes for ledgers in the four.
- `SearchItem.entry` of a shared result carries `home`, the viewer's amounts in their own currency, as `ProjectedExpense.home` does in the projection. Older servers leave it out; clients then show the household's currency, as before.
- The entries CSV (`GET /api/export/entries`, `entries.csv` in the full export) writes each amount with its currency's decimals (`1240` yen, `12.345` dinars, before always two), and fills `Original amount`, `Original currency` and `Exchange rate` for a shared expense paid in another currency than its household's too (the rate is household units per unit paid).
- The server replaces the provisional rate of a shared expense with the published one once the rates worker has a publication for its date ([shared expenses](shared-expenses.md#provisional-rates)): `rate`, `rateStatus` (`published`), `rateDate`, `totalCents` and the splits change and the revision goes up, with an `expense.rate_published` audit event. Clients refresh the expense like any other change; a stale edit gets the usual `409 expense.changed`.

## Quotas and sign-up limits

Contract 2.10.0 (MAZ-147). Operators: [quotas and limits](../self-hosting/quotas.md). Every control is off by default, so a client sees these answers only from a server that turned them on.

- `GET /api/usage` answers the signed-in account's `Usage`. Show it where storage or OCR is explained; an older server answers `404 API route not found.`
- `POST /api/receipts` may answer `403 Your receipt storage is full. Remove receipts you no longer need, then try again.` (`quota.receipt_storage`). Nothing was stored; keep the pending receipt and let the person remove others.
- Receipt text and meaning-search embeddings past a monthly quota wait for the next month. Nothing fails: the receipt is stored and attached, its text arrives later.
- With `Auth__RequireVerifiedEmail` on a server that sends email, `POST /api/receipts`, `POST /api/receipt-email` and the invitation email operations answer `403 Verify your email address first. Open the link we sent you, or send a new one from Settings.` (`auth.email_unverified`) until the account's email is verified. Offer the existing Resend link.
- `POST /api/auth/register` may answer `429` with `Retry-After`: `rate_limit.registration` (too many sign-ups from this network today) or `rate_limit.new_accounts` (the server's daily cap, also on a first sign-in with a provider). Both lift at the next UTC day.
- Every rate limit is shared by all of the server's API processes; the answers are unchanged.

## Recurring rules in another currency

Contract 2.8.0 (MAZ-151). Rules: [ledger](ledger.md#entries-in-several-currencies).

- A personal `Recurring` rule may carry `originalAmount`, `originalCurrency` and `rate`, all three or none. `originalCurrency` is a listed code other than the ledger's, and `total` must equal `originalAmount × rate`, rounded once, half up, to the ledger currency's minor units. A rule never carries `rateStatus` or `rateDate`: `PUT /api/ledger` refuses either (`400 Invalid ledger data.`). Shared household rules are unchanged and still refuse the fields.
- The server stores and returns the fields unchanged and never materializes the rule. The clients record each of its entries in that currency at the last rate used for it, marked `provisional`, and replace it with the published rate on a later sync.
- A server before 2.8.0 refuses a ledger with such a rule, so deploy the API before the clients that send one. A client before 2.8.0 keeps the rule's home amounts and records its entries in the home currency.
- Storage: nullable `original_amount`, `original_currency` and `rate` on `ledger_recurring` (migration `AddRecurringCurrencies`). Golden cases: `contracts/fixtures/currency.json` (`ledgers` named `recurring rule …`, `recurringRules`).

## Error codes

Since contract 2.1.0 (MAZ-187) every error body carries a stable, machine-readable `code` next to the English `error` message, for example `{"error":"Your data changed on another device. Please refresh and try again.","code":"ledger.conflict"}`. The message is unchanged, so clients that read only `error` keep working.

- A code is `area.snake_case` and names one failure. It never changes meaning; a new failure gets a new code rather than reusing one. Codes are only ever added, so a client treats a code it doesn't know like its status.
- Failures that share one message can have different codes. Receipt uploads, for example, answer `receipt.unsupported_type` or `receipt.invalid_name` with the same "Choose a photo or PDF smaller than 10 MB." message, and `receipt.too_large` or `receipt.unsupported_file` with "This file is not a supported photo or PDF, or exceeds 10 MB.".
- A server before contract 2.1.0 sends `error` only.
- `ErrorCodes` (`apps/backend/src/Penny.Backend.Domain/Errors/ErrorCodes.cs`) is the catalogue. The `Error` schema in `contracts/openapi.json` lists every value, and the .NET `DocumentationTests` and the web `tests/api-errors.test.ts` (against `src/api/errorCodes.ts`) fail when the three disagree. The integration tests check that every error they assert carries a catalogued code.
- A body that isn't `application/json` still counts as no body on the JSON endpoints, so validation answers it (for example `400 Invalid ledger data.`, `ledger.invalid`). It does not become `415`; see [legacy compatibility](legacy-compatibility.md#decisions).

Messages ending in "…" are shortened here; `<household>` is the household's name.

| Code | Status | Message |
| --- | --- | --- |
| `account.creator_with_members` | 409 | You created <household>, and other people are still in it. … |
| `account.unsettled` | 409 | Settle every monthly balance in <household> before you delete your account. |
| `account.wrong_password` | 400 | Your password is incorrect. |
| `auth.duplicate_email` | 409 | An account with this email already exists. Please sign in. |
| `auth.email_unverified` | 403 | Verify your email address first. Open the link we sent you, or send a new one from Settings. |
| `auth.email_in_use` | 409 | Another account already uses this email. |
| `auth.email_managed` | 403 | Your sign-in provider manages your email. Change it with your provider. |
| `auth.invalid_credentials` | 401 | Email or password is incorrect. |
| `auth.invalid_new_password` | 400 | Use a new password of 10–256 characters. |
| `auth.invalid_registration` | 400 | Enter a valid email and a password of 10–256 characters. |
| `auth.no_password` | 403 | Your account signs in with your sign-in provider, so it has no password to change. |
| `auth.oidc_account_exists` | 409 | This account already exists. Please try signing in again. |
| `auth.oidc_email_in_use` | 409 | An account already uses this email. Sign in with its existing method; automatic account linking is disabled. |
| `auth.oidc_registration_disabled` | 403 | New single sign-on accounts are disabled on this server. |
| `auth.registration_disabled` | 403 | Account registration is disabled on this server. |
| `auth.sign_in_required` | 401 | Please sign in to continue. |
| `auth.wrong_current_password` | 400 | Your current password is incorrect. |
| `email_verification.invalid_token` | 400 | This verification link is invalid or has expired. |
| `email_verification.unknown_email` | 404 | No account uses this email. Emails match exactly after trimming and lowercasing. |
| `expense.account_not_found` | 400 | Payment account not found. |
| `expense.already_paid` | 409 | This share is already paid. |
| `expense.changed` | 409 | Expense changed. Refresh and try again. |
| `expense.destination_currency` | 400 | The destination must use the same currency. |
| `expense.invalid_year` | 400 | Invalid year. |
| `expense.not_found` | 404 | Expense not found. |
| `expense.paid_delete` | 409 | Paid expenses cannot be deleted. |
| `expense.paid_locked` | 409 | Paid expenses cannot change payer, total, month or household. |
| `expense.paid_shares` | 409 | Paid expenses cannot change share allocations. |
| `expense.payer_not_member` | 400 | The payer must be a current household member. |
| `expense.payer_only_account` | 403 | Only the payer can attach a payment account. |
| `expense.payer_own_share` | 400 | The payer cannot pay their own share. |
| `expense.payment_forbidden` | 403 | Only the debtor or expense payer can record this payment. |
| `expense.payments_closed` | 409 | This month already has monthly reimbursements. Settle the remaining monthly balance instead. |
| `expense.positive_share` | 400 | Choose a member with a positive share. |
| `expense.receipt_unavailable` | 400 | Receipt is not available to this household. |
| `health.database_unavailable` | 503 | Database is unavailable. … |
| `health.disk_space` | 503 | Receipt storage is low on free disk space. … |
| `health.permissions` | 503 | Database user cannot read compatibility metadata. … |
| `health.postgres_version` | 503 | The backend requires PostgreSQL 18 or 19. |
| `health.receipt_storage` | 503 | Receipt storage is not writable. … |
| `health.schema` | 503 | Database schema is missing or incompatible. … |
| `health.search_extensions` | 503 | Database is missing the pg_trgm or vector extension. … |
| `household.already_member` | 409 | You are already a member. |
| `household.creator_cannot_be_removed` | 400 | The creator cannot remove themselves. |
| `household.creator_cannot_leave` | 409 | The creator cannot leave while other members remain. |
| `household.creator_only` | 403 | Only the household creator can manage members. |
| `household.currency` | 400 | Household currency must match your ledger currency. Not sent since contract 2.6.0 (kept for older servers). |
| `household.invalid_data` | 400 | Invalid household data. |
| `household.invalid_invite` | 400 | Invite code is invalid or expired. |
| `household.not_found` | 404 | Household not found. |
| `household.trip_currency` | 400 | Trip currency must match your ledger currency. Not sent since contract 2.6.0 (kept for older servers). |
| `household.trip_not_found` | 404 | Trip not found. |
| `household.unsettled_archive` | 409 | Settle all monthly balances before archiving. |
| `household.unsettled_exit` | 409 | Settle every monthly balance before leaving. |
| `inbound_mail.bad_signature` | 401 | The request signature is missing or invalid. |
| `inbound_mail.empty` | 400 | The message is empty. |
| `inbound_mail.rate_limited` | 429 | Too many messages for this address. Try again later. |
| `inbound_mail.too_large` | 413 | The message is too large. |
| `inbound_mail.unknown_address` | 404 | Unknown address. |
| `invite.invalid_email` | 400 | Enter a valid email address. |
| `invite.joined` | 409 | They already joined with this invitation. |
| `invite.not_found` | 404 | Invitation not found. |
| `invite.too_many` | 429 | Too many invitation emails today. Try again tomorrow, or share a code instead. |
| `ledger.conflict` | 409 | Your data changed on another device. Please refresh and try again. |
| `ledger.currency_mismatch` | 400 | Your ledger currency must match your active households. Not sent since contract 2.6.0 (kept for older servers). |
| `ledger.foreign_receipt` | 400 | Receipt does not belong to this account. |
| `ledger.invalid` | 400 | Invalid ledger data. |
| `ledger.linked_account` | 400 | Remove household expense links before deleting this payment account. |
| `mail.disabled` | 404 | This server doesn't send email. |
| `oidc.expired` | 401 | Sign-in expired. Please try again. |
| `oidc.invalid_response` | 400 | Invalid sign-in response. |
| `oidc.native_not_configured` | 400 | This sign-in provider can't be used from the app's own sign-in. |
| `oidc.not_configured` | 404 | Single sign-on is not configured. |
| `oidc.not_verified` | 401 | Sign-in could not be verified. Please try again and allow access to your verified email. |
| `oidc.provider_not_configured` | 404, 400 | This sign-in provider is not configured on the server. |
| `oidc.provider_unavailable` | 400 | The sign-in provider is unavailable. Please try again. |
| `oidc.redirect_not_configured` | 400 | This sign-in redirect is not configured on the server. |
| `oidc.too_many_attempts` | 403 | Too many sign-in attempts. Try again later. |
| `origin.forbidden` | 403 | This origin is not allowed. |
| `password_reset.invalid_email` | 400 | Enter a valid email address. |
| `password_reset.invalid_password` | 400 | Enter a password of 10–256 characters. |
| `password_reset.invalid_token` | 400 | This reset code is invalid or has expired. |
| `password_reset.unknown_email` | 404 | No account uses this email. Emails match exactly after trimming and lowercasing. |
| `profile.avatar_managed` | 403 | Your sign-in provider manages your picture. Change it with your provider. |
| `profile.invalid_body` | 400 | Send displayName as a string or null, and namePromptDismissed as true. |
| `profile.invalid_name` | 400 | Enter a name of 1 to 60 characters, without line breaks or control characters. |
| `profile.invalid_picture` | 400 | Choose a PNG, JPEG, HEIC or WebP picture up to 10 MB. |
| `profile.name_managed` | 403 | Your sign-in provider manages your name. Change it with your provider. |
| `profile.picture_not_found` | 404 | Picture not found. |
| `profile.unreadable_picture` | 400 | Penny couldn't read this picture. Choose another one. |
| `push.invalid_device` | 400 | Invalid push device. |
| `quota.receipt_storage` | 403 | Your receipt storage is full. Remove receipts you no longer need, then try again. |
| `rate_limit.auth` | 429 | Too many attempts. Please try again in 15 minutes. |
| `rate_limit.inbound_mail` | 429 | Too many recipient list requests. Try again later. |
| `rate_limit.invite` | 429 | Too many invite attempts. Try again later. |
| `rate_limit.new_accounts` | 429 | This server isn't accepting new accounts right now. Try again tomorrow. |
| `rate_limit.registration` | 429 | Too many new accounts from this network today. Try again tomorrow. |
| `rate_limit.search` | 429 | Too many searches. Try again in a minute. |
| `rate_limit.telemetry` | 429 | Too many telemetry reports. Try again later. |
| `receipt.changed` | 409 | A receipt changed while you were saving. Reload and try again. |
| `receipt.invalid_name` | 400 | Choose a photo or PDF smaller than 10 MB. |
| `receipt.not_found` | 404 | Receipt not found. |
| `receipt.outdated_client` | 400 | Update Penny to upload receipts. |
| `receipt.too_large` | 400 | This file is not a supported photo or PDF, or exceeds 10 MB. |
| `receipt.unsupported_file` | 400 | This file is not a supported photo or PDF, or exceeds 10 MB. |
| `receipt.unsupported_type` | 400 | Choose a photo or PDF smaller than 10 MB. |
| `receipt_email.invalid_senders` | 400 | Allowed senders must be email addresses or domains, at most 50 of them. |
| `receipt_email.invalid_update` | 400 | Send extend: true, allowedSenders, or both to change the receipt address. |
| `receipt_email.no_address` | 404 | There is no receipt address. Create one first. |
| `receipt_email.not_enabled` | 404 | Receipt email is not enabled on this server. |
| `receipt_email.too_many_addresses` | 429 | Too many new receipt addresses today. Try again tomorrow. |
| `receipt_inbox.invalid_filter` | 400 | status must be to_attach or attached. |
| `receipt_inbox.not_found` | 404 | Inbox item not found. |
| `recurring.payer_not_current` | 400 | Payer must be a current member. |
| `recurring.rule_changed` | 409 | Recurring rule changed. Refresh and try again. |
| `recurring.rule_not_found` | 404 | Recurring rule not found. |
| `request.failed` | 4xx | The request could not be completed. |
| `request.invalid` | 400 | Invalid request. |
| `request.invalid_json` | 400 | Invalid JSON. |
| `request.timed_out` | 503 | The request timed out. Please retry. |
| `request.too_large` | 413 | The upload is too large. |
| `route.not_found` | 404 | API route not found. |
| `search.invalid_cursor` | 400 | Invalid search cursor. |
| `search.invalid_request` | 400 | Invalid search request. |
| `search.timed_out` | 503 | Search took too long. Please retry. |
| `server.busy` | 503 | The server was busy. Please retry. |
| `server.error` | 500 | The server could not complete this request. |
| `settlement.month_not_found` | 404 | Month not found. |
| `settlement.month_open` | 409 | Record reimbursements on the last day of the month or later. |
| `settlement.not_involved` | 403 | Only people involved can record a reimbursement. |
| `settlement.not_suggested` | 409 | This is no longer the full suggested reimbursement. |
| `settlement.same_member` | 400 | Choose two different members. |
| `settlement.trip_not_found` | 404 | Trip not found. |
| `split.distinct_members` | 400 | Select distinct members. |
| `split.every_member` | 400 | Provide one split for every eligible member. |
| `split.exact_amounts` | 400 | Exact splits need amounts. |
| `split.percent_amounts` | 400 | Percentage splits need percentages. |
| `split.total_mismatch` | 400 | Split shares must add up to the expense total. |
| `telemetry.invalid` | 400 | The telemetry report is not valid. |
| `telemetry.media_type` | 415 | Send telemetry as uncompressed application/json. |
| `telemetry.off` | 404 | Client telemetry is off on this server. |
| `telemetry.too_large` | 413 | The telemetry report is too large. |

## Drift gates

`apps/web/tests/domain/contracts.test.ts` checks unique operations and resolved refs, fixture schema subsets (including the sanitized `http-journey.json`, which the .NET `LedgerTests` replay over HTTP), substring fixtures and design trace coverage. Its matcher is not a complete JSON Schema engine; Redocly validates the OpenAPI document separately (CI). The .NET integration suites exercise every operation on real PostgreSQL.
