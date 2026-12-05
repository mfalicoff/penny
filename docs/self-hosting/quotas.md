# Quotas, shared rate limits and sign-up controls

MAZ-147. A server that lets strangers sign up pays for what each account stores and computes. These settings limit that per account, keep every rate limit across several API containers, and slow down mass sign-ups. **Everything is off by default**: a self-hosted server for one family limits nothing it didn't before. Usage is measured either way, so you can see it before deciding on limits.

- [What is measured](#what-is-measured)
- [Quotas](#quotas)
- [Sign-up controls](#sign-up-controls)
- [Rate limits across containers](#rate-limits-across-containers)
- [Seeing usage](#seeing-usage)
- [Suggested values for a hosted beta](#suggested-values-for-a-hosted-beta)

## What is measured

| Resource | What counts | Period |
| --- | --- | --- |
| Receipt storage | Bytes of every receipt the account owns: uploads, captured photos and emailed receipts | Always (deleting receipts frees it) |
| OCR jobs | Receipt text extraction attempts (Tesseract and poppler, [receipt OCR](operations.md#receipt-text-ocr)). A retried attempt counts again, since it costs CPU again | UTC calendar month |
| Embeddings | Passages embedded for meaning search: one per personal entry or shared expense written ([search](../reference/search.md)), plus one per chunk of receipt text. A shared expense counts for its payer, a receipt chunk for the receipt's owner | UTC calendar month |

Monthly counts are stored in `penny.account_usage` (account, month, resource, amount) when a worker claims the work. Storage is summed from `penny.receipts`. Search queries are not counted: the search rate limit already bounds them. Deleting an account deletes its usage rows.

## Quotas

Set in `deploy/api.env` (or the NixOS module's `settings`). `0` or unset means no quota.

| Setting | Bounds | When an account reaches it |
| --- | --- | --- |
| `Quotas__ReceiptStorageMegabytes` | 0–10,000,000 (MiB) | An upload that would go over is refused with `403 Your receipt storage is full. Remove receipts you no longer need, then try again.` (code `quota.receipt_storage`) and nothing is stored. The check and the insert run under the account's row lock, so concurrent uploads can't overshoot together. An emailed receipt that would go over is rejected (`quota_exceeded`) and never reaches the Inbox. |
| `Quotas__OcrJobsPerMonth` | 0–100,000,000 | The account's receipts stay *pending*: they upload and attach as usual, and their text is read at the start of the next UTC month. Other accounts are not held up. |
| `Quotas__EmbeddingsPerMonth` | 0–1,000,000,000 | The account's new entries are found by text and typo search at once, and by meaning from the start of the next UTC month, when their passages are embedded. |

The monthly quotas are checked when a worker claims work, a batch at a time, so an account can go over by at most one batch: the OCR worker's concurrency (`Ocr__Concurrency`) or 32 passages. The `receipts-ocr` and `search-rebuild` maintenance commands are not limited, but their work is still counted.

`GET /api/usage` (contract 2.10.0) tells a signed-in person their use, the server's quota for each resource (`null` when none) and when the monthly counts start again:

```json
{
  "receiptStorageBytes": { "used": 734003, "limit": 524288000 },
  "ocrJobs": { "used": 12, "limit": 200 },
  "embeddings": { "used": 340, "limit": null },
  "resetsAt": "2027-01-01T00:00:00+00:00"
}
```

## Sign-up controls

| Setting | Default | Behavior |
| --- | --- | --- |
| `Auth__RegistrationsPerClientPerDay` | `0` (off) | Password sign-ups from one client address (IPv6 by /56) per UTC day. Over it: `429 Too many new accounts from this network today. Try again tomorrow.` (`rate_limit.registration`). Behind a proxy, set `Auth__TrustedProxies` or every visitor shares one count ([reverse proxies](../reference/authentication.md#reverse-proxies)). |
| `Auth__NewAccountsPerDay` | `0` (off) | New accounts on the whole server per UTC day, password and provider sign-ups together. Over it: `429 This server isn't accepting new accounts right now. Try again tomorrow.` (`rate_limit.new_accounts`). |
| `Auth__RequireVerifiedEmail` | `false` | While the server sends email ([email delivery](email.md)), an account must open its verification link before it uploads receipts, creates a receipt address or sends invitation emails: `403 Verify your email address first…` (`auth.email_unverified`). Sign-in, the ledger, households and search work as before. Without email delivery the setting does nothing, because nobody could verify. |

Only attempts that would create an account count: a typo or an email already in use doesn't. Details: [sign-up abuse controls](../reference/authentication.md#sign-up-abuse-controls-maz-147).

`Auth__AllowRegistration=false` and the providers' `AllowRegistration` still close sign-up entirely.

## Rate limits across containers

Every rate limit counts in PostgreSQL (`penny.rate_limit_windows`), so with several API containers behind `web` each limit is shared, not multiplied: `Auth__RateLimitPermits=40` allows 40 sign-in attempts per client per 15 minutes across all of them. The table holds only hashes of the client key and is cleaned every ten minutes. Each limited request adds one small write. If PostgreSQL can't be reached the request is let through and the API logs `Rate limit store unavailable`; the request then fails on its own, since every limited route needs the database. Details: [shared rate limits](../reference/authentication.md#shared-rate-limits-maz-147).

## Seeing usage

**Dashboard.** With [telemetry](operations.md#telemetry-opentelemetry) on, the API refreshes usage gauges every five minutes and the **Penny usage and cost** dashboard ([observability](observability.md#dashboards)) shows totals, accounts at a quota, receipts refused for storage, and the ten largest accounts per resource **by rank**. Account ids are never exported as metric labels.

**Command.** To name those accounts, run on the API container:

```sh
docker compose -f deploy/compose.yaml exec api dotnet Penny.Backend.Api.dll usage --top 10
docker compose -f deploy/compose.yaml exec api dotnet Penny.Backend.Api.dll usage --user <account id>
```

`usage` prints a tab-separated table (resource, rank, account id, amount) on stdout and the totals on stderr; `--user` prints one account's use and quotas. It reads only, never prints emails, and uses `ConnectionStrings__Postgres` and the `Quotas__*` settings. Find an account's email from its id with `SELECT email FROM penny.users WHERE id = '<id>'` when you need to contact them.

## Suggested values for a hosted beta

Starting points, to adjust once the dashboard shows real use:

```sh
Quotas__ReceiptStorageMegabytes=500
Quotas__OcrJobsPerMonth=300
Quotas__EmbeddingsPerMonth=20000
Auth__RegistrationsPerClientPerDay=5
Auth__NewAccountsPerDay=200
Auth__RequireVerifiedEmail=true
```
