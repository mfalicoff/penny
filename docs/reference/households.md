# Household and shared-trip membership (MAZ-56)

The .NET API serves the household and shared-trip **membership, invitation, trip and archive** operations with the paths, envelopes, status codes and messages of `contracts/openapi.json`, in a fixed check order. See the [behavior notes](#behavior-notes) below.

Code: `Domain/Households` (request schemas, local join day, settlement rule), `Application/Households/HouseholdService` (rules, check order, audit), `Persistence/Repositories/PostgresHouseholdRepository` and `PostgresHouseholdTransaction` (transactions and row locks), `Api/Controllers/HouseholdsController`, `Api/Households/InviteRateLimit`. Tests: `UnitTests/Households` and the real-PostgreSQL `IntegrationTests/Controllers/Household*Tests` and `Http/HouseholdPolicyTests`.

Shared expenses, splits, individual payments and the personal projection are served by MAZ-57 ([shared expenses](shared-expenses.md)). Shared recurrence is served by MAZ-59 ([shared recurrence](shared-recurrence.md)). Monthly recap, reimbursements and the audit endpoint are served by MAZ-58 ([settlement](settlement.md)). Push is described in [push](push.md) and search in [search](search.md).

## Endpoints

All operations require a session (cookie or bearer). Unknown households, households the caller never joined and, for writes, archived households all answer `404 Household not found.`, so they cannot be told apart.

| Operation | Route | Success | Who |
| --- | --- | --- | --- |
| `getApiHouseholds` | `GET /api/households` | `200 {households}` | Households the caller has **ever** joined (current or former member), not archived, newest first |
| `postApiHouseholds` | `POST /api/households` | `201 {household}` | Anyone; the caller becomes creator and first member |
| `postApiHouseholdsTrips` | `POST /api/households/trips` | `201 {household}` with `trip` | Same, for a shared trip |
| `getApiHouseholdsId` | `GET /api/households/{id}` | `200 {household, members}` | Current and former members, also after archiving |
| `patchApiHouseholdsId` | `PATCH /api/households/{id}` | `200 {household}` | Creator |
| `patchApiHouseholdsIdTrip` | `PATCH /api/households/{id}/trip` | `200 {household}` | Creator, shared trips only |
| `postApiHouseholdsIdInvites` | `POST /api/households/{id}/invites` | `201 {code, expiresAt}` | Creator |
| `getApiHouseholdsIdEmailInvites` | `GET /api/households/{id}/email-invites` | `200 {items}` | Creator; email on ([invitations by email](#invitations-by-email)) |
| `postApiHouseholdsIdEmailInvites` | `POST /api/households/{id}/email-invites` | `202` invitation | Creator; email on |
| `postApiHouseholdsIdEmailInvitesInviteIdResend` | `POST /api/households/{id}/email-invites/{inviteId}/resend` | `202` invitation | Creator; email on |
| `deleteApiHouseholdsIdEmailInvitesInviteId` | `DELETE /api/households/{id}/email-invites/{inviteId}` | `200 {ok:true}` | Creator; email on |
| `postApiHouseholdsJoin` | `POST /api/households/join` | `200 {household}` | Anyone with a live code (rate limited) |
| `postApiHouseholdsIdLeave` | `POST /api/households/{id}/leave` | `200 {ok:true}` | Current members |
| `deleteApiHouseholdsIdMembersUserid` | `DELETE /api/households/{id}/members/{userId}` | `200 {ok:true}` | Creator |
| `postApiHouseholdsIdArchive` | `POST /api/households/{id}/archive` | `200 {ok:true}` | Creator |

`household` is `{id, name, currency, creatorId, createdAt, memberCount, trip?}`: `createdAt` is Unix milliseconds, `memberCount` counts current members, and `trip: {startDate, endDate}` appears only for shared trips. Members are `{userId, email, joinedAt, joinedOn?, leftAt?, currency?}`, one per account, from the account's **latest** membership period, ordered by `joinedAt` then `userId`. A former member sees only the members who had joined by the time they left. `currency` (contract 2.6.0) is a current member's home (ledger) currency, so clients can show a balance in it too; it is omitted for former members.

## Validation and errors

Errors use `{error: string}`. Request bodies: unknown keys are ignored, optional fields may be absent but never `null`, numbers must be JavaScript safe integers (`240.0` is 240), names are trimmed with JavaScript whitespace rules and then must be 1–80 UTF-16 units, currencies are any listed ISO 4217 code (contract 2.6.0, `isCurrency`; before 2.6.0 `CAD`/`USD`/`EUR`/`GBP`; an unknown or lower-case code is invalid), `timezoneOffsetMinutes` is −840..720, dates are real `YYYY-MM-DD` days from 2000-01-01 to 2100-12-31 and a trip's end is not before its start. Any schema failure is `400 Invalid household data.`; malformed JSON is `400 Invalid JSON.`.

| Operation | Checks in order |
| --- | --- |
| Create / create trip | body (`400 Invalid household data.`). Since contract 2.6.0 the currency need not be the creator's ledger currency; servers before 2.6.0 refused it (`400 Household currency must match your ledger currency.` / `400 Trip currency must match your ledger currency.`) |
| Rename / update trip | current member of an unarchived household (`404 Household not found.`) → creator (`403 Only the household creator can manage members.`) → body (`400`) → trip update on a regular household (`404 Trip not found.`) |
| Invite / archive | member (`404`) → creator (`403`) → archive only: every month settled, or for a shared trip every member's whole-trip balance zero (`409 Settle all monthly balances before archiving.`) |
| Join (any ledger currency since 2.6.0) | body: `code` is 10 hex characters, any case (`400 Invalid household data.`) → code exists and is unexpired (not replaced), household not archived (`400 Invite code is invalid or expired.`) → not already a current member (`409 You are already a member.`) |
| Leave | current member (`404`) → creator with other current members (`409 The creator cannot leave while other members remain.`) → caller settled in every month, or across the whole trip for a shared trip (`409 Settle every monthly balance before leaving.`) |
| Remove | caller is a current member (`404`) → caller is creator (`403`) → target is not the creator (`400 The creator cannot remove themselves.`) → target is a current member (`404`) → target settled (`409 Settle every monthly balance before leaving.`) |

`POST /api/households/join` has its own fixed 10-minute window of 20 attempts per client (the same client key as the sign-in limit; IPv6 grouped by /56): `429 Too many invite attempts. Try again later.` with `Retry-After`. `Auth__InviteRateLimitPermits` (default 20, 1–10,000) sets the budget. As with sign-in, the draft-8 `RateLimit` headers are not sent, and since MAZ-147 the counters are in PostgreSQL, shared by every API process ([shared rate limits](authentication.md#shared-rate-limits-maz-147)).

## Membership rules

- **Membership periods.** Membership is stored only as `household_member_periods`. Creating a household opens the creator's period; each join opens a new period, so a former member who rejoins keeps the earlier periods. Leaving or removal closes the open period at the current instant (never before it began, even if instance clocks differ). At most one period per member is open (partial unique index).
- **Local join day.** Clients send `Date#getTimezoneOffset()` minutes on create and join. The server records `joinedOn`, the member's local calendar day at that instant, so a member who joins at 9:30 p.m. in Toronto (already the next day in UTC) can share expenses dated that local day. Without an offset `joinedOn` is absent and date-based expense rules ([MAZ-57](shared-expenses.md#eligible-members-historical-participant-sets)) derive the day from the join instant shifted by the expense request's offset. Join days are not clamped to a trip's travel range.
- **Historical expenses.** Joining never changes existing expenses, splits or payments. A member who joins after historical expenses owes nothing for them and may leave immediately.
- **Creator restrictions.** Only the creator renames, edits trip dates, invites, removes members and archives. The creator cannot remove themselves and cannot leave while other members remain; once alone, the creator may leave, which leaves the household with no members (it is kept, as before).
- **Settlement.** A member may leave, or be removed, only when their balance is zero in **every** month; months are independent, so a credit in one month never offsets a debt in another. Archiving requires every member to be settled in every month. A month's balance is computed exactly as the month recap: the payer is credited each live (not deleted) expense total, each split debits its member, and every reimbursement in that month (monthly reimbursements and individual expense payments alike) credits the sender and debits the recipient. MAZ-56 reads these rows; MAZ-57 writes expenses, splits and individual payments, MAZ-58 monthly reimbursements ([settlement](settlement.md)). A shared trip settles as a whole instead: a member may leave or be removed when their balance across the whole trip is zero, and a trip may be archived when every member's trip balance is zero, whatever each month shows ([settlement](settlement.md#shared-trips-settle-as-a-whole)). Account deletion follows the same rule for each household.
- **Former members** keep their history: the household stays in their list until archived, and they can still read its detail and the expenses they have a share in ([MAZ-57](shared-expenses.md)). They can no longer act on it (`404`).
- **Archive** hides the household from every list, refuses every membership change (`404`) and revokes outstanding invites. Members can still read the archived household's detail.

## Invitations

- A code is 5 random bytes from the BCL `RandomNumberGenerator`, written as 10 upper-case hex characters. Only `SHA-256(code)` (lower-case hex) is stored in `household_invites.code_hash`, so stored hashes cannot be replayed. Codes are accepted in any case.
- A code expires 10 minutes after it is issued (`expiresAt` is Unix milliseconds; valid while `expiresAt > now`).
- A household has one live shared code: issuing a new code deletes the previous one. Emailed invitations keep their own codes.
- **A code admits any number of accounts** until it expires or is replaced, so one code can be shared with a group. Joining never consumes or marks it (`household_invites.used_at` stays empty). Each account still joins only once: a current member gets `409 You are already a member.`

## Several currencies

Contract 2.6.0 (MAZ-151 phase 2). A household's or shared trip's `currency` is any listed currency and is the one its balances, suggested payments, reimbursements and splits use (integer minor units of it; a yen trip has none). It is fixed at creation. Members keep their personal ledgers in their own currency: the server no longer compares them on create or join, and `PUT /api/ledger` no longer refuses a currency that differs from a household's (ledger check 3 is gone). The error codes `household.currency`, `household.trip_currency` and `ledger.currency_mismatch` stay in the contract for older servers but are not sent.

Each member's home currency is listed with the members (`currency`). Shared expenses may be paid in another currency, and each member sees them in their own: [shared expenses](shared-expenses.md#several-currencies). Settlement is unchanged by currencies.

## Shared trips and personal trip links

A shared trip is a household with a travel range (`households.trip_start/trip_end`). Its membership is the same period-based membership as any household; the travel range never gates membership (members may join before, during or after it) and changing the range never moves expenses or memberships, because bookings are often dated outside it.

A **personal** ledger trip may point to a shared trip with `sharedHouseholdId` (ledger v2). That link is private ledger data, written only through `PUT /api/ledger`: joining, leaving, removal or archiving never add, change or clear it, and it does not make anyone a member. The ledger only checks that the household exists.

The browser (MAZ-93, [web README](../../apps/web/README.md#trips-maz-93)) uses this link to share a personal trip: it creates the shared trip, then saves the link through the durable offline ledger, and archives the new trip again if that save fails. The personal trip's expenses are never sent to the shared trip; they stay private and show only to their owner as "Only you", counted in that person's spending and never in the trip total or anyone's balance. A shared trip settles as a whole, not by month: its balances and suggested payments add up across the whole trip ([settlement](settlement.md#shared-trips-settle-as-a-whole)).

## Transactions, locking and concurrency

Every mutation runs in one READ COMMITTED transaction in `PostgresHouseholdRepository.WriteAsync`; a failure, cancellation or timeout rolls back everything, including the audit row. Reads (`list`, `detail`) use one REPEATABLE READ snapshot.

- **Household lock first.** Every membership writer (rename, trip, invite, join, leave, remove, archive) first locks the household row, then re-checks membership and creator rights inside the lock. Writers of one household therefore serialize; settlement checks see the committed state the change is based on. Shared-expense writers take the same lock before changing expenses, splits or payments (MAZ-57, see [shared expenses](shared-expenses.md#transactions-locking-and-concurrency); MAZ-58 reimbursements do too, see [settlement](settlement.md#transactions-locking-idempotency-and-recovery)), so the settlement check stays race-free.
- **No ledger lock.** Before contract 2.6.0, create and join locked the member's `ledgers` row to compare currencies with ledger check 3. Members now keep their ledgers in any currency ([several currencies](#several-currencies)), so membership writers lock only the household and a ledger save never waits for them.
- **Invite re-check under the lock.** The join reads the invite to find its household, locks the household, then reads the invite again. Issuing a new code and archiving hold the same household lock while they delete invites, so a code replaced or revoked by a concurrent request is rejected (`400 Invite code is invalid or expired.`) and never admits anyone after its replacement commits. Joins of one household serialize on the household lock, so concurrent joins of different accounts with one code each succeed exactly once, and the same account racing itself opens one period (the loser gets `409 You are already a member.`; the partial unique index on open periods is the backstop).
- Locks are taken with EF `ExecuteUpdate` statements that rewrite a column with its own value; PostgreSQL holds the row lock until commit. This keeps the [raw SQL inventory](postgresql.md#raw-sql-inventory) unchanged, and the lock does not block foreign-key checks of rows that merely reference the household. The order (household, then invites and periods) matches the [documented lock order](postgresql.md#concurrency-and-transactions), and ledger saves never lock households, so these writers cannot deadlock with each other or with ledger saves. No request is retried by the server.

Verified with real PostgreSQL: eight accounts using one code at once (each joins exactly once), one account joining twice at once (one open period), join against archive, leave against removal, leave against archive, join against a ledger currency change (both commit), and join against invite replacement.

**Search (MAZ-121).** Search evaluates membership periods and splits inside its own query (the household-view rule), so join, leave/removal and archive write nothing for search: access changes exactly when these transactions commit ([search](search.md#implementation-maz-121)).

### Invitations by email

When the server sends email (MAZ-124, [email delivery](../self-hosting/email.md)), the creator can also invite an address. Every route answers `404 This server doesn't send email.` while email is off; the shared code keeps working either way.

- `POST /api/households/{id}/email-invites` `{email}` stores the invitation (`household_email_invites`, one row per household and normalized address) and queues its email (`mail_outbox`) in the household's transaction, then answers `202` with `{id, email, status, createdAt, sentAt, expiresAt}`. The mail worker sends it later. Inviting an address that already has an invitation resends it.
- The code is issued when the email is sent, under the household lock: 10 upper-case hex characters like a shared code, stored only as SHA-256 in `household_email_invites.code_hash`. It works for `Email__InviteHours` (72 by default) after sending and **joins once**: the join clears it in the join's transaction. A resend issues a new code when its email is sent; the earlier code works until then. If the household was archived, the invitation revoked or used, or the inviter is no longer its creator when the worker gets to it, nothing is sent.
- `status`: `sending` (queued, or a resend not yet sent), `waiting` (sent, unused, unexpired), `expired`, `joined`, or `failed` (the mail server refused it for good, for example an unknown mailbox).
- `POST .../email-invites/{inviteId}/resend` queues a new email (`409 They already joined with this invitation.` after a join). `DELETE .../email-invites/{inviteId}` revokes it: its code stops working, an unsent email is not sent, and it leaves the list. Archiving revokes every invitation.
- Limits: `429 Too many invitation emails today. Try again tomorrow, or share a code instead.` once the creator caused `Email__AccountMessagesPerDay` emails, or the address received `Email__RecipientMessagesPerDay`, in the last 24 hours. Joining keeps its own rate limit.
- The invitee joins with `POST /api/households/join`, which accepts shared and emailed codes alike, with the same checks (already a member) and the same error for any unusable code.

## Audit

Membership operations write audit rows in the same transaction: `household.created`, `trip.created` (after: household view), `household.renamed` and `trip.edited` (before/after views), `invite.created` (after `{expiresAt}`), `invite.emailed` (MAZ-124, written when an invitation email issues its code; after `{expiresAt}`, never the address), `invite.revoked` (an emailed invitation revoked), `member.joined` (after `{userId}`), `member.left` and `member.removed` (before `{userId}`, actor is the remover) and `household.archived` (after `{householdId}`). They are stored as `jsonb`; the audit endpoint is MAZ-58's ([settlement](settlement.md#audit-history)).

## Behavior notes

- **Archived households.** Archiving deletes outstanding invites, and a code for an archived household answers `400 Invite code is invalid or expired.`
- **Concurrency.** PostgreSQL serializes writes per household and per member ledger with row locks.
- **Stored text.** Names containing NUL or unpaired UTF-16 surrogates are invalid (`400 Invalid household data.`) because PostgreSQL text cannot hold them; route ids containing them are `404`. Same rule as the ledger.
- **Ordering ties.** Households created in the same millisecond are ordered by id.
- **Rate limit.** The invite limit is configurable (`Auth__InviteRateLimitPermits`, default 20) and sends `Retry-After` without the draft-8 `RateLimit` headers.
- **Period end.** A period never ends before it began (a guard against clock differences between instances).
- Instants are stored as `timestamptz` truncated to whole milliseconds, so responses carry millisecond values. A leave records one instant.
