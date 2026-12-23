# Operations runbook

[Documentation](../README.md) · [Self-hosting](deployment.md)

Running a v2 deployment from [`deploy/compose.yaml`](deployment.md): monitoring, logs, PostgreSQL operations, backup and restore, maintenance, and what to do when something fails. The shorthand `penny` below stands for `docker compose -f deploy/compose.yaml`. Maintenance commands run inside the `api` container (`penny exec api dotnet Penny.Backend.Api.dll <command>`) with the API's database login and the receipt settings already configured. PostgreSQL commands run in the bundled `postgres` container as its `POSTGRES_USER` (your `PENNY_DB_USER`), over the container's local socket. Nothing here puts a password on a command line.

## Monitoring

| Endpoint | Meaning | Use |
| --- | --- | --- |
| `GET /api/health` | The API process is serving (no dependency checks) | Liveness: restart only if this fails |
| `GET /api/ready` | Ready for traffic: PostgreSQL, schema, extensions and receipt storage all pass | Readiness, uptime alerting, load balancers |
| `GET /nginx-health` | nginx in `web` is up | `web` container health |

The `api` container's health check runs `dotnet Penny.Backend.Api.dll health-probe` (it calls its own `/api/ready`), so `docker compose ps` shows `unhealthy` whenever readiness fails. `/api/ready` returns 503 with `Retry-After: 5` and one of these messages. It never changes the database or leaks connection details:

| Code | Message starts with | Action |
| --- | --- | --- |
| `unavailable` | "Database is unavailable." | PostgreSQL down, unreachable, wrong credentials or TLS: see [database loss](#postgresql-is-down-or-unreachable) |
| `postgres-version` | "The backend requires PostgreSQL 18 or 19." | Point at a PostgreSQL 18 or 19 server |
| `permissions` | "Database user cannot read compatibility metadata…" | The API's login cannot read schema `penny`: [database privileges](#database-privileges-missing) |
| `search-extensions` | "Database is missing the pg_trgm or vector extension…" | [Extension missing](#extension-missing) |
| `schema` | "Database schema is missing or incompatible…" | Restart the API so it migrates, and check its startup log ([migration failed](#migration-failed)); with `Database__MigrateOnStartup=false`, run `migrate`. Or you are running an older build against a newer schema ([rollback](deployment.md#roll-back)) |
| `receipt-storage` | "Receipt storage is not writable…" | [Receipt volume](#receipt-volume-not-writable-or-full) |
| `disk-space` | "Receipt storage is low on free disk space…" | [Receipt volume](#receipt-volume-not-writable-or-full) |

Suggested alerts: `/api/ready` non-200 for 2 minutes; any `"LogLevel":"Error"` or `"Critical"` line; PostgreSQL volume above 80% full; backups older than a day; `search-verify` or `receipts-verify` exiting non-zero in a scheduled run. With [telemetry](#telemetry-opentelemetry) on, the [reference Grafana stack](observability.md) provisions alerts for these and for 5xx ratio, latency, job lag and failures, and app crashes, with dashboards for each area.

## Logs

The API writes one JSON object per line to stdout (`docker compose logs api`):

```json
{"Timestamp":"2026-11-09T23:58:27.113Z","EventId":180337991,"LogLevel":"Information","Category":"Penny.Backend.Api.Middleware.RequestCorrelationMiddleware","Message":"HTTP GET api/health responded 200 in 321.7 ms","State":{"Method":"GET","Route":"api/health","StatusCode":200,"ElapsedMilliseconds":321.6696,"{OriginalFormat}":"HTTP {Method} {Route} responded {StatusCode} in {ElapsedMilliseconds:0.0} ms"},"Scopes":[{"Message":"ConnectionId:0HNPUNLCAQ8QQ","ConnectionId":"0HNPUNLCAQ8QQ"},{"Message":"RequestId:abc-123","RequestId":"abc-123","{OriginalFormat}":"RequestId:{RequestId}"}]}
```

- **Correlation.** nginx sends its `$request_id` as `X-Request-Id`; the API keeps a well-formed id (1–64 of `A–Z a–z 0–9 - _ . :`) or issues one, uses it as the trace identifier, returns it in the `X-Request-Id` response header and puts `RequestId` in the scope of every line written for that request. Users reporting a failure can give you the response header. 500 errors log `API request failed (<ExceptionType>); request <RequestId>, trace <TraceId>`, where `<TraceId>` is the W3C trace id (`-` when the request was not traced); with [telemetry](#telemetry-opentelemetry) on, search traces by either id.
- **Access line.** One `Information` line per request with the method, the **route template** (for example `api/households/{id}`), status and duration. 499 means the client disconnected.
- **Never logged:** request or response bodies, query strings, concrete paths, cookies, bearer tokens, passwords, reset or invite codes, OIDC codes and tokens, APNs device tokens, connection strings, SQL parameter values, exception messages and stack traces from request handling, search text and financial text. ASP.NET's own request logging (which includes raw paths) is turned off. Workers log counts, provider reason codes and exception types only. Tests enforce this for search, password reset and the access log.
- **Levels.** `Logging__LogLevel__Default=Warning` in `api.env` drops the access lines. Startup and shutdown lines come from `Microsoft.Hosting.Lifetime`.
- **Retention.** Configure your container runtime's log rotation (for Docker, the `json-file` driver's `max-size`/`max-file` options or a log shipper). Logs contain email-free operational data but should still be kept private.
- **Other services.** nginx writes its standard access log (client address, path, status) to stdout, and PostgreSQL its server log. The nginx access log contains concrete paths and query strings; restrict it accordingly.

## Telemetry (OpenTelemetry)

MAZ-127. The API can send **traces, metrics and logs** over OTLP to your OpenTelemetry Collector or Grafana Alloy (and from there to Tempo, Mimir/Prometheus and Loki). It is **off** unless `OTEL_EXPORTER_OTLP_ENDPOINT` is set in `deploy/api.env`; then all three signals are on. Only the HTTP host exports; maintenance commands (`migrate`, `search-rebuild`, …) do not. The collector must be reachable from the `api` container (run it on the `penny` network or give its host address).

```sh
# deploy/api.env
OTEL_EXPORTER_OTLP_ENDPOINT=http://alloy:4317
OTEL_RESOURCE_ATTRIBUTES=deployment.environment.name=home
# OTEL_EXPORTER_OTLP_HEADERS=Authorization=Basic%20…   (a secret: keep api.env mode 0600)
```

| Setting | Default | Notes |
| --- | --- | --- |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | unset (telemetry off) | Absolute `http://` or `https://` URL without credentials, query or fragment. For `grpc`, the collector address (`:4317`); for `http/protobuf`, the base URL (`:4318`) to which `/v1/traces`, `/v1/metrics` and `/v1/logs` are appended |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `grpc` | `grpc` or `http/protobuf` |
| `OTEL_EXPORTER_OTLP_HEADERS` | none | Comma-separated `key=value` pairs (values URL-encoded) sent with every export, typically authentication. A secret |
| `OTEL_EXPORTER_OTLP_TIMEOUT` | 10000 | Milliseconds per export attempt |
| `OTEL_EXPORTER_OTLP_{TRACES,METRICS,LOGS}_{ENDPOINT,PROTOCOL,HEADERS,TIMEOUT}` | the general value | Per-signal overrides. A per-signal endpoint is used as given (include `/v1/traces` etc. for `http/protobuf`) and needs the general endpoint set too |
| `OTEL_SERVICE_NAME` | `penny-backend` | Otherwise taken from `service.name` in `OTEL_RESOURCE_ATTRIBUTES`. `service.version` is the build version |
| `OTEL_RESOURCE_ATTRIBUTES` | none | `key=value,…`, for example `deployment.environment.name=home,service.instance.id=api-1` |
| `OTEL_TRACES_SAMPLER` / `OTEL_TRACES_SAMPLER_ARG` | `parentbased_always_on` | `always_on`, `always_off`, `traceidratio`, `parentbased_always_on`, `parentbased_always_off` or `parentbased_traceidratio`; the argument is a ratio from 0 to 1, for the ratio samplers only. Parent-based samplers follow the sampled flag of an incoming `traceparent` |
| `OTEL_METRIC_EXPORT_INTERVAL` | 60000 | Milliseconds between metric exports |
| `OTEL_BSP_SCHEDULE_DELAY` / `OTEL_BLRP_SCHEDULE_DELAY` | 5000 / 1000 | Milliseconds between span / log batch exports |
| `OTEL_SDK_DISABLED` | `false` | `true` turns telemetry off even with an endpoint |

Other standard `OTEL_*` variables the .NET SDK supports (batch sizes, attribute limits, compression, certificates) work as OpenTelemetry documents them. The settings in the table are checked at startup: an invalid endpoint, protocol, header list, timeout, sampler, ratio, interval or resource attribute list stops the API before it listens, with a message that names the variable and never echoes its value.

Export runs in the background, in batches. A slow, failing or unreachable collector never fails or delays a request: the exporter gives up after its timeout and drops that batch (tests check this against a collector that accepts connections and never answers). Nothing is buffered on disk, so a collector outage is a gap in your data, not a growing queue.

### What each signal contains

- **Traces.** One server span per request, named by method and **route template** (`PUT api/ledger`), with the standard HTTP server attributes (such as `http.request.method`, `http.route`, `http.response.status_code`, `url.scheme`, `server.address`, `network.protocol.version`, `user_agent.original`) and `penny.request_id` (the `X-Request-Id`). Its children are a span per PostgreSQL command (`db.query.text` is the parameterized statement; `db.namespace`, `server.address`) and a span per outgoing HTTP call to the OIDC provider or APNs (`url.full` is reduced to the origin, such as `https://api.push.apple.com`). Failed requests carry the error status and `error.type` (the status code). An incoming W3C `traceparent` is honoured, so a client's trace continues into the API, and outgoing provider calls pass the trace context on. Background workers trace each pass that claimed work as `push.delivery`, `search.embedding` or `recurrence` (attributes `penny.job`, `penny.job.items` and, on failure, `error.type`), with their SQL as children. `/api/health` and `/api/ready` requests and idle worker polls are not traced.
- **Metrics.** ASP.NET Core and Kestrel (`http.server.request.duration`, `http.server.active_requests`, `kestrel.*`, `aspnetcore.routing.*`, `aspnetcore.rate_limiting.*`, `aspnetcore.diagnostics.exceptions`), outgoing HTTP (`http.client.request.duration` and related), the .NET runtime (`dotnet.gc.*`, `dotnet.thread_pool.*`, `dotnet.process.*` and related) and the Npgsql pool (`db.client.connection.*`, `db.client.operation.duration`, pool name `penny-backend`). App metrics:

  | Metric | Attributes | Meaning |
  | --- | --- | --- |
  | `penny.auth.sign_ins` | `penny.auth.method` (`password`, `oidc`, `registration`), `penny.outcome` (`success`, `failure`), and on failure `error.type` (`invalid`, `unauthorized`, `forbidden`, `not_found`, `conflict`, `error`) | Sign-in attempts |
  | `penny.rate_limit.rejections` | `penny.rate_limit.policy` (`auth`, `invites`, `search`, `client-telemetry`, `inbound-mail-recipients`, and since MAZ-147 `registrations` and `new-accounts`) | Requests refused with 429 |
  | `penny.rate_limit.store_errors` | `penny.rate_limit.policy` | Requests let through because the shared rate-limit store (PostgreSQL) could not be reached (MAZ-147) |
  | `penny.quota.refusals` | `penny.usage.resource` (`receipt_storage`) | Receipt uploads and emailed receipts refused for the account's storage quota (MAZ-147) |
  | `penny.usage.amount`, `penny.usage.accounts`, `penny.usage.at_quota` (gauges) | `penny.usage.resource` (`receipt_storage`, `ocr`, `embeddings`) | Server-wide usage: receipt bytes, this month's OCR jobs and embeddings, accounts, and accounts at each quota; refreshed every five minutes while telemetry is on ([quotas](quotas.md#seeing-usage)) |
  | `penny.usage.top` (gauge) | `penny.usage.resource`, `penny.usage.rank` (`1`–`10`) | The ten largest accounts' usage by rank, never their ids |
  | `penny.ledger.conflicts` | none | `PUT /api/ledger` refused with 409 (stale revision) |
  | `penny.household.joins` | `penny.outcome`, and on failure `error.type` | Invite-code joins |
  | `penny.job.lag` (seconds, histogram) | `penny.job` (`push.delivery`, `search.embedding`, `recurrence`) | Time from when work became due (push message created, embedding owed, start of the occurrence's UTC day) to when a worker claimed it |
  | `penny.job.items` | `penny.job` | Items claimed by worker passes |
  | `penny.job.failures` | `penny.job`, `error.type` (exception type name) | Failed items or passes; each is retried |
  | `penny.mail.deliveries` | `penny.mail.kind` (`password-reset`, `household-invite`, `email-verification`), `penny.mail.outcome` (`sent`, `deferred`, `failed`, `dropped`) | Outbox emails recorded by a delivery pass ([email delivery](email.md#delivery-retries-and-failures)) |
- **Logs.** The same structured `ILogger` records as the console, at the same levels (`Logging__LogLevel__*`): the formatted message, its template and structured values, the `RequestId` scope, and the trace and span ids of the request or worker pass that wrote them, so a Loki line links to its Tempo trace.

### Privacy guarantees

The [log rules](#logs) apply to every signal. Spans and metrics carry ids, route templates, status codes, fixed vocabularies and exception type names, never user content. No signal contains passwords, session or bearer tokens, cookies, invite or reset codes, OIDC codes or tokens, client secrets, APNs device tokens, connection strings, SQL parameter values, request or response bodies, query strings or concrete paths, search text, emails, names, notes or amounts. Exception messages and stack traces are not recorded on spans. A client's `traceparent` links its request to the API's spans but never decides whether they are sampled. Opt-in client telemetry from the apps follows the same rules and is scrubbed again by the API before it is forwarded ([client telemetry](observability.md#client-telemetry)). Integration tests run registration, sign-in, ledger saves and conflicts, household invites and joins, password reset, search, OIDC sign-in and an unexpected error with telemetry on. They fail if any of those values appears in any exported span, metric or log record.

## Shutdown and restarts

`docker compose stop` sends SIGTERM. The API stops accepting connections, finishes in-flight requests for up to `Backend__ShutdownTimeoutSeconds` (30), stops the workers (in-flight leases expire and are taken over after a restart) and exits. Compose waits 45 seconds before killing it. PostgreSQL gets 60 seconds for a clean checkpoint. Restarting or recreating containers keeps all data in the named volumes. The smoke test checks sessions, households and receipts across `restart`, `down`/`up`, a PostgreSQL stop/start, and a restore.

## Connections and pool sizing

Each API process opens at most `Database__MaxPoolSize` (default 20) connections. Pools start empty, idle connections close, and connect and command timeouts are 5 seconds. The startup migration and `migrate` use one connection; `search-rebuild`/`search-verify` use two; receipt commands use the API's pool settings. Keep `processes × MaxPoolSize + 5` below PostgreSQL's `max_connections` minus the connections reserved for the administrator. Diagnose with `penny exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'`:

```sql
-- Connections per role and state
SELECT usename, state, count(*) FROM pg_stat_activity WHERE datname = 'penny' GROUP BY 1, 2 ORDER BY 1, 2;
-- Long-running statements
SELECT pid, usename, now() - query_start AS running, state, left(query, 80) FROM pg_stat_activity
WHERE datname = 'penny' AND state <> 'idle' ORDER BY running DESC LIMIT 10;
SHOW max_connections;
```

## Disk

```sql
SELECT pg_size_pretty(pg_database_size('penny'));
SELECT relname, pg_size_pretty(pg_total_relation_size(relid)) FROM pg_statio_user_tables
WHERE schemaname = 'penny' ORDER BY pg_total_relation_size(relid) DESC LIMIT 10;
```

```sh
penny exec api df -h /var/lib/penny/receipts
penny exec postgres df -h /var/lib/postgresql
```

Readiness fails with `disk-space` when the receipt volume has less than `Receipts__MinFreeMegabytes` (100) free. PostgreSQL itself stops accepting writes when its volume fills; readiness then reports `unavailable` or requests fail with 503. Grow the volume before it is full: WAL and vacuum need headroom.

## Back up

A complete backup is three things: the database dump, the receipt files, and the receipt master key (`PENNY_RECEIPT_KEY`, kept in your secret manager's own backup, never next to the data). **Dump the database first, then copy the receipt files.** The API writes a receipt's file before its row and never rewrites files, so every row in the dump has its file in the later copy. No write freeze is needed.

```sh
stamp=$(date -u +%Y%m%dT%H%M%SZ); umask 077
penny exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --schema=penny --format=custom' > "penny-$stamp.dump"
penny exec -T api tar -C /var/lib/penny/receipts -cf - . > "penny-receipts-$stamp.tar"
```

For an external PostgreSQL, run `pg_dump` with client tools of the server's major version or newer from a host that can reach it, using a password file (`PGPASSFILE`) and `sslmode=verify-full`. Store backups encrypted and off the host; they contain password hashes, sessions and financial data, including the unencrypted text extracted from receipts ([receipt OCR](#receipt-text-ocr)). Do not run `receipts-sweep` between the dump and the file copy.

The dump restores to its point in time. To lose nothing after it, enable WAL archiving and point-in-time recovery on the database (built into most managed services; for the bundled container use a tool such as pgBackRest or WAL-G against the `penny-postgres` volume) and back up the receipt volume at least as often.

**Deleted accounts age out of backups.** When someone deletes their account (Settings › Profile › Delete account), the live database and receipt volume lose their data at once, but older dumps and file copies still hold it. The apps tell people that backups keep deleted data for up to **30 days**, so keep that promise: delete or overwrite dumps, receipt copies and WAL archives older than 30 days (for example a daily job that removes `penny-*.dump` and `penny-receipts-*.tar` older than 30 days, and a pgBackRest or WAL-G retention of 30 days or less). A backup restored after someone deleted their account brings that account back; delete it again in the app or ask the person to.

## Restore

Restore into a **clean** environment, with the same release that took the backup (or a newer one) and the same receipt master key. This is exactly what the smoke test does on every CI run.

```sh
penny down                                   # keep volumes until the restore is verified elsewhere
# New project or new volumes: e.g. a fresh checkout, or `penny down -v` once copies are safe
penny up -d --wait postgres                  # an empty server; PENNY_DB_USER owns the database
penny exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" --set=ON_ERROR_STOP=1 -c "CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public; CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;"'
penny exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges --exit-on-error' < penny-$stamp.dump
penny run --rm --no-deps -T --entrypoint tar api -C /var/lib/penny/receipts -xf - < penny-receipts-$stamp.tar
penny up -d --wait                           # the API migrates (no-op or forward), then api and web
penny exec api dotnet Penny.Backend.Api.dll receipts-verify   # exit 0: every receipt decrypts
penny exec api dotnet Penny.Backend.Api.dll receipts-sweep    # drop files newer than the dump
penny exec api dotnet Penny.Backend.Api.dll search-verify     # exit 2 means rebuild (below)
```

The dump holds schema `penny` only, so the extensions are created first. With `--no-owner --no-privileges`, everything restored belongs to the restoring user, which here is the API's login; the target's `PENNY_DB_USER` therefore need not match the source's (a dump from an install that used `penny_migrator` restores into `penny`). For an external PostgreSQL, restore into an empty database as the API's login (it needs `CREATE` on the database, and an administrator creates the extensions first), or as an administrator followed by `ALTER SCHEMA penny OWNER TO <login>` and `REASSIGN OWNED BY <administrator> TO <login>` in that database; then start the API. Sessions survive a restore, so signed-in devices keep working; edits made after the backup are gone ([reconciliation](#write-reconciliation-after-a-rollback)).

**Restore drill.** At least monthly and before each upgrade that contains a migration, restore the latest backup into a separate Compose project (`docker compose -p penny-drill -f deploy/compose.yaml --env-file drill.env …` on a different `PENNY_PORT` and `PENNY_SUBNET`, with the production receipt key). Sign in, download a receipt, run the three verify commands, then `down -v` the drill.

## Maintenance

**Vacuum and statistics.** Autovacuum is on by default and sufficient. After a restore, run `ANALYZE` so the planner has statistics:

```sh
penny exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c ANALYZE'
```

**Index health.** The search indexes are the ones that grow with churn: `ix_search_documents_owner_trgm` and `ix_search_documents_document_trgm` (GIN, `pg_trgm`) and `ix_search_documents_embedding` (HNSW, pgvector). To rebuild one without blocking reads or writes, as the API's login (the schema owner) or an administrator:

```sql
REINDEX INDEX CONCURRENTLY penny.ix_search_documents_embedding;
SELECT indexrelid::regclass, pg_size_pretty(pg_relation_size(indexrelid)) FROM pg_index
WHERE indrelid = 'penny.search_documents'::regclass;
-- An interrupted REINDEX CONCURRENTLY leaves an invalid index: find and rebuild it.
SELECT indexrelid::regclass FROM pg_index WHERE NOT indisvalid;
```

Never create, drop or alter Penny's tables or indexes by hand; schema changes ship only as EF migrations, which the API applies on startup ([changing the schema](../reference/postgresql.md#changing-the-schema)).

**Search reconciliation.** Search documents and embeddings are derived data. `search-verify` is read-only and prints `{Documents, Missing, Orphaned, StaleText, PendingEmbeddings, StaleModel, ReceiptTexts, MissingReceiptText, StaleReceiptText, PendingReceiptText}`, exiting 0 when all but the two totals are zero and 2 otherwise (pending embeddings and pending receipt text are normal for a short while after writes and uploads). `search-rebuild [--user USER_ID]` recomputes documents and the normalized text and chunks of stored receipt text (it never re-runs OCR), and embeds what is missing. `MissingReceiptText` means a linked receipt has no text yet: run [`receipts-ocr`](#receipt-text-ocr). Run it after a restore that `search-verify` flags and after an upgrade whose release notes say the search model or normalization changed. The embedding model is pinned in the image, so it changes only with a release.

```sh
penny exec api dotnet Penny.Backend.Api.dll search-verify
penny exec api dotnet Penny.Backend.Api.dll search-rebuild
```

**Receipts.** `receipts-verify` decrypts every receipt and reports `{Receipts, Verified, Missing, Corrupt, Unreferenced, Bytes}` (exit 2 on missing or corrupt files). `receipts-sweep [--dry-run]` deletes receipts nothing links to once they are older than `Receipts__UnlinkedRetentionDays` (the API also does this every six hours), then removes unreferenced files older than an hour, including orphaned raw emailed receipts under `inbound/` ([receipts](../reference/receipts.md#commands)).

**Password resets.** `penny exec api dotnet Penny.Backend.Api.dll reset-password user@example.com` issues a one-time code ([password reset](../reference/authentication.md#password-reset-maz-123)). It also works when email is on, for example while the mail server is down.

**Email.** Reset and invitation emails, their retries and their reason codes are in [email delivery](email.md#troubleshooting).

## Receipt text (OCR)

MAZ-125 makes the text of receipts searchable: search finds an entry or shared expense by what is printed on its receipt (a store name, an item), by substring, typo and meaning ([search](../reference/search.md#receipt-text-maz-125)).

**Everything runs on this server.** Receipts are never sent to a third-party service. PDFs with an embedded text layer are read directly by poppler's `pdftotext`; photos (JPEG, PNG, GIF, WebP) are decoded by libvips and scanned PDF pages (fewer than 40 letters or digits of embedded text) are rendered by `pdftoppm`, then read by Tesseract. Each program runs as a short-lived child process fed through standard input and read from standard output, so the decrypted receipt exists only in the API's memory (its buffers, and every engine output buffer, are zeroed after use) and never on disk. HEIC/HEIF photos are not readable by Tesseract's image library and are marked `unsupported`.

**Per-account quota (MAZ-147).** Each claimed attempt counts as one OCR job for the receipt owner's UTC month. With `Quotas__OcrJobsPerMonth` set, an account that reached it keeps its receipts `pending` until the next month, without holding up anyone else's ([quotas](quotas.md)). `receipts-ocr` is not limited.

**Any file is read with bounded memory and CPU.** A file's size says nothing about its pixels: a 400-byte PDF can declare a 100-inch page and a 1 MB PNG 30000 × 30000 pixels, which rendered or decoded in full need gigabytes (measured: `pdftoppm -r 300` on such a page took 36 s and 1.78 GB, Tesseract on the bitmap 2.7 GB). Nothing is ever decoded at full size:

- Photos: `vipsheader` reads the dimensions from the header, then `vipsthumbnail` shrinks while decoding (JPEG and WebP decode at reduced scale; PNG and GIF stream line by line) to an 8-bit gray image at most 2500 pixels wide, aspect ratio kept, never enlarged. The 30000 × 30000 PNG takes 2.3 s and 107 MB.
- Scanned PDF pages: `pdfinfo` reads each page's size and `pdftoppm` renders it at `min(300, 2500 / page width in inches)` dpi, so the bitmap is at most 2500 pixels wide. The 100-inch page renders at 25 dpi in 0.3 s and 29 MB.
- Long receipts are OCRed in horizontal strips of at most 4000 rows (overlapping by 120 rows, one at a time, joined top to bottom, lines read twice in the overlap dropped), so Tesseract's memory does not grow with the receipt's length. PDF strips are rendered one by one.
- At most 40 million pixels per photo or page are read (2500 × 16000, or 1000 × 40000). A taller one is read from the top down to that ceiling; the text is stored (`done`) with `failure = truncated`.
- Backstop: every engine program runs under util-linux `prlimit` with `Ocr__EngineMemoryMegabytes` (default 1024) of address space and `Ocr__TimeoutSeconds` of CPU time. A program that exceeds them fails (`resource-limit`), which counts as a failed attempt; after `Ocr__MaxAttempts` the receipt is `failed`. On top, limit the whole service: the Compose `api` service has `mem_limit: ${PENNY_API_MEMORY:-3g}` and `pids_limit: 1024`, the NixOS unit `MemoryMax=3G` and `TasksMax=1024` (`services.penny.memoryMax`, `tasksMax`). Size it at about 1 GiB for the API and search model plus `Ocr__EngineMemoryMegabytes` per `Ocr__Concurrency`. If the kernel kills the process during an extraction, the attempt is still counted (it is counted when claimed), and a receipt whose last attempt was claimed and never finished is `failed` with `lease-expired` instead of run again.

**The extracted text is stored unencrypted** in PostgreSQL (`receipt_texts.content` and its normalized `search_text`, plus embedding chunks in `receipt_text_chunks`) so it can be indexed. The receipt file itself stays AES-GCM encrypted on the receipt volume. Treat database dumps and backups as containing receipt contents: protect them like the receipt volume. The text is deleted when the last entry, shared expense or shared rule linking the receipt lets go of it (removal, replacement, deletion), in the same transaction.

**How it runs.** An upload only queues the receipt (`pending`) in its own insert; it never waits for or fails because of OCR. The `Ocr__Worker` (on by default) then extracts it, stores the result with its status (`done`, `failed` or `unsupported`), the engine identity (`tesseract 5.3.4 (eng+fra); poppler 24.02.0`), the method (`text`, `ocr` or `mixed`), the page count and a timestamp, and queues its chunks for the search embedding worker. Until the text is extracted and embedded, the entry matches by its own fields only. A corrupt file (one the engines cannot parse) is `failed` at once: the same bytes and engine give the same result, so retrying only costs CPU. Other failed attempts (unreadable file, engine error, time limit, resource limit) may be transient and are retried after 30 s, 1, 2, 4 … minutes (at most an hour); the receipt is `failed` after `Ocr__MaxAttempts`. Every claim counts as an attempt, so a crash during extraction cannot retry a receipt forever. Rows are leased like the other outboxes, so several API processes may run the worker; each runs up to `Ocr__Concurrency` engines at once, so the OCR concurrency on a host is the sum (a `receipts-ocr` command run while the API worker is on doubles it: size memory for that, or run the backfill with `Ocr__Worker=false` on the API).

| Setting | Default | Notes |
| --- | --- | --- |
| `Ocr__Worker` | `true` | `false` stops this process from extracting (another may). When on, the programs and every language's data are checked at startup and the host fails before listening if one is missing |
| `Ocr__Languages` | `eng+fra` | Tesseract language codes joined by `+` (the multilingual search model is tested with English and French) |
| `Ocr__Tesseract` | `tesseract` | Program path or name on `PATH` |
| `Ocr__PopplerDirectory` | `PATH` | Absolute directory holding `pdftotext`, `pdfinfo` and `pdftoppm` |
| `Ocr__VipsDirectory` | `PATH` | Absolute directory holding libvips' `vipsheader` and `vipsthumbnail` |
| `Ocr__TessdataDirectory` | Tesseract's default | Absolute language data directory (`TESSDATA_PREFIX`) |
| `Ocr__EngineLimits` | `true` on Linux | Run every engine program under `prlimit` with the limits below (`false`: no per-process limits; macOS has no `prlimit`) |
| `Ocr__Prlimit` | `prlimit` | util-linux `prlimit` path or name on `PATH` |
| `Ocr__EngineMemoryMegabytes` | 1024 | Address space of each engine process (256–16384); its CPU time is limited to `Ocr__TimeoutSeconds` |
| `Ocr__Concurrency` | 1 | Receipts extracted at once per process (1–8); each uses one CPU thread |
| `Ocr__TimeoutSeconds` | 120 | Per receipt, all pages; the engine is killed when it passes |
| `Ocr__MaxPages` | 10 | Only the first pages of a PDF are read |
| `Ocr__MaxFileMegabytes` | 10 | Larger receipts are `unsupported` (uploads are limited to 10 MiB anyway) |
| `Ocr__MaxAttempts` | 4 | Failed attempts before `failed` |
| `Ocr__PollSeconds` | 5 | Idle delay between passes |

Extracted text is cut at 20,000 characters (about ten dense pages: typo matching costs grow with the length of every receipt a viewer can read, see [search](../reference/search.md#receipt-text-maz-125)) and split into at most 32 chunks of 512 model tokens.

**Engine and language data.** The container image installs `tesseract-ocr`, `tesseract-ocr-eng`, `tesseract-ocr-fra`, `poppler-utils` and `libvips-tools` at pinned versions from the base image's Ubuntu 26.04 archive (`prlimit` comes with the base image's util-linux). To read another language, build a derived image (`FROM ghcr.io/mfalicoff/penny-api`, `USER root`, `apt-get install tesseract-ocr-deu`, `USER $APP_UID`) and set `Ocr__Languages=eng+fra+deu`. The NixOS module wires the programs and data from `services.penny.ocr` ([NixOS](nixos.md)). For a bare-metal or development host, install Tesseract 5 with the language data, poppler-utils, libvips' command-line tools (`libvips-tools`, `vips`) and util-linux (the Nix dev shell provides them). With the worker on, the host fails at startup when one of them is missing.

**Backfill and re-runs.** Receipts uploaded before MAZ-125 have no text. `receipts-ocr` queues every **linked** receipt without text (one referenced by an entry, a live shared expense or a shared rule), every `failed` receipt and every receipt extracted by another engine version or language set, then extracts and embeds them in the command's own process (the worker does not need to be running) and prints counts. An unlinked receipt without text is left alone: its text was deleted when its last link let go (or it was never linked since an upload before MAZ-125), and the backfill must not bring it back; linking it again queues it. `--user USER_ID` limits it to one user's uploads; `--all` re-runs every receipt that has text; `--status` only reports `{Receipts, Missing, Pending, Done, Failed, Unsupported, OtherEngine}` (`Missing`: linked receipts without text). Run it once after upgrading to MAZ-125, and after an engine upgrade or a change of `Ocr__Languages`. It uses the same bounds and settings as the worker, and adds its own `Ocr__Concurrency` to the API worker's while both run.

```sh
penny exec api dotnet Penny.Backend.Api.dll receipts-ocr --status
penny exec api dotnet Penny.Backend.Api.dll receipts-ocr
```

**Resources.** Text PDFs take milliseconds. One OCR page takes about 1–3 s of one CPU core and 150–250 MB of memory on the development host (Ryzen 7 5800X, 300 dpi page, Tesseract 5.5); expect roughly twice that on the reference i7-4790K. With the default concurrency of 1, a backfill of 1,000 photo receipts takes on the order of an hour on modest hardware and leaves the other cores to the API; raise `Ocr__Concurrency` to 2 on a quad-core host if backfills should finish sooner. Stored text is small (a receipt is typically 0.5–3 kB, plus about 1.5 kB of vector per chunk).

**Troubleshooting.**

- *The host does not start: "OCR language data is missing for fra".* Install that language's data (`tesseract-ocr-fra`, or `enableLanguages` on Nix), point `Ocr__TessdataDirectory` at it, or remove it from `Ocr__Languages`. "The OCR program tesseract could not be started" means it is not installed or `Ocr__Tesseract` / `Ocr__PopplerDirectory` are wrong. A process that should not extract can set `Ocr__Worker=false`.
- *Receipts stay `pending`.* No process runs the worker, or rows are waiting for their retry time. `receipts-ocr --status` shows the counts; the `penny.job.lag` and `penny.receipt_text.results` metrics (job `receipt.text`) show progress and outcomes.
- *Receipts are `failed`.* `failure` says why: `corrupt` (the file cannot be parsed), `unreadable` (the encrypted file is missing or fails authentication: run `receipts-verify`), `timeout` (raise `Ocr__TimeoutSeconds` or lower `Ocr__MaxPages`), `resource-limit` (an engine ran out of its `Ocr__EngineMemoryMegabytes` or CPU time), `lease-expired` (the process died during the last attempt, e.g. killed for memory: check the service's memory limit and logs), `engine-error`. After fixing the cause, `receipts-ocr` retries every failed receipt.
- *A receipt is `done` with `failure = truncated`.* The photo or page was taller than 40 million pixels at OCR scale; its top part was read. Search finds it by that part.
- *A receipt is `unsupported`.* `unsupported-format` (HEIC/HEIF) or `too-large`. Re-uploading a HEIC photo as JPEG makes it readable.
- *A receipt's text is wrong or poor.* OCR quality depends on the photo (focus, contrast, crumpling). Text and typo matches still work on the parts that were read.
- Logs and telemetry carry only failure codes and exception type names, never receipt text, file names or ids.

## Emailed receipts

[Setup](deployment.md#emailed-receipts) · [design](../plans/email-receipts.md). Logs and metrics carry only outcome and reason codes, never addresses, senders, subjects or content.

- **Metrics** (the *Emailed receipts* row of the Penny background jobs dashboard): `penny.inbound_mail.ingress` by outcome (`accepted`, `duplicate`, `unknown_address`, `rate_limited`, `too_large`, `invalid`, `unauthorized`), `penny.inbound_mail.results` by outcome (`done`, `retry`, `lease_lost` or a reason code) and `penny.inbound_mail.duration`. A steady `unauthorized` count means the Worker's secret differs from `InboundMail__WebhookSecret`, or something other than the Worker is calling the endpoint.
- **Reason codes** on rejected and failed messages (`penny.inbound_messages.reason_code`): `headers_too_large`, `too_deep`, `too_many_parts`, `decoded_too_large`, `html_too_large`, `unparseable`, `timeout`, `sender_not_allowed`, `render_too_large`, `render_too_many_pages`, `render_invalid`, `render_unavailable` (penny-render was down for every attempt), `unreadable` (the raw file was missing or didn't decrypt), `lease_expired` (the worker died on the last attempt).
- **Retention:** raw mail is encrypted under `Receipts__Root/inbound/`, deleted as soon as a message is converted, and kept 7 days for rejected or failed messages. `receipts-sweep` also removes orphaned files under `inbound/`. Unhandled inbox items are discarded after `InboundMail__InboxRetentionDays`; files linked to an entry are never deleted.

### penny-render is down

Messages back off (30 s, 2 min, 8 min) and fail as `render_unavailable` after the fourth attempt. Check `docker compose ps penny-render` and its health check; it restarts on crash. Failed raw mail stays 7 days, but there is no replay command yet, so ask senders to resend.

### Mail is refused

Unknown or revoked addresses, and senders over a limit, are refused during the SMTP session by the Worker, so senders see a bounce from their own provider. If every message is refused with a temporary failure, the Worker hasn't been able to fetch the recipient list for over an hour: check the tunnel or Access policy and the shared secret.

## PostgreSQL

### Database user, connections and TLS

| Login | Used by | Privileges |
| --- | --- | --- |
| `PENNY_DB_USER` (default `penny`) | The API: startup migration, serving and maintenance commands (`ConnectionStrings__Postgres`) | Owns schema `penny` and its objects; creates and alters them. In the bundled container it is the image's `POSTGRES_USER`, so also the superuser of that dedicated server |
| An administrator (for example `postgres`) | External servers, and installs from before the [single database user](deployment.md#single-database-user): extensions, role administration | Superuser or the provider's admin role; never given to the API |

Installs upgraded from separate roles keep `penny_migrator` as the API's login. It owns the schema but is not a superuser; the bundled container's `postgres` superuser keeps the old administrator password.

**Trade-off.** The API's login owns the schema, so a compromised API process can alter or drop Penny's tables, not just change rows. Releases before this one split a schema-owning migration role from a runtime role limited to DML, which readiness enforced. That split was removed by design: one login, no grants to re-apply after each migration and no one-shot migration container are simpler to run and upgrade. On an external server, a non-superuser login limits the damage to Penny's own database; keep backups and point-in-time recovery either way.

Connection strings are Npgsql key/value strings (`Host=…;Port=…;Database=…;Username=…;Password=…;SSL Mode=…`). Compose assembles them from `deploy/.env`. Use `SSL Mode=VerifyFull` (plus `Root Certificate=` for a private CA) for every server outside the Compose network. The bundled container is reachable only on the internal network and uses no TLS. Penny forces pooling bounds, connect, command and cancellation timeouts, disables parameter logging and error detail, and disables Kerberos/GSS negotiation unless `GSS Encryption Mode` is set explicitly. The server needs `client_connection_check_interval` (1 second), so a statement whose command timed out stops instead of holding its locks ([client connection checks](deployment.md#client-connection-checks)).

### Migrations and locks

On startup the API (or `migrate`, with `Database__MigrateOnStartup=false`) takes the session advisory lock `0x50454E4E59`, checks PostgreSQL 18 or 19, creates missing extensions when its login may, refuses a database with migrations unknown to the build and applies pending migrations (each in its own transaction). Workers and the HTTP listener start only afterwards. An API that finds the lock held, or the database unreachable, logs `Waiting to migrate the database (migration-lock)` (or `(database)`), followed by the same redacted reason, and retries every 2 seconds for up to 5 minutes, then exits. If a migration seems stuck:

```sql
-- The advisory lock shows as classid 80, objid 1162760793
SELECT l.pid, a.usename, now() - a.backend_start AS connected, a.state FROM pg_locks l JOIN pg_stat_activity a USING (pid)
WHERE l.locktype = 'advisory' AND l.classid = 80 AND l.objid = 1162760793;
```

The lock belongs to that session and is released when it ends. Terminate it (`SELECT pg_terminate_backend(<pid>)`) only after confirming no migration is still running. The interrupted migration's transaction rolls back.

### Extensions

`pg_trgm` (keyword and typo matching) and `vector` (pgvector 0.8 or later, meaning search) must exist in `public`. The bundled image ships both (pgvector 0.8.7), and the API creates them on its first start as the container's superuser. When the API's login may not create them (`vector` needs a superuser), run `CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public; CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;` as an administrator once. Check:

```sql
SELECT extname, extversion FROM pg_extension WHERE extname IN ('pg_trgm', 'vector');
SELECT name, default_version FROM pg_available_extensions WHERE name IN ('pg_trgm', 'vector');
```

To upgrade pgvector within a release: `ALTER EXTENSION vector UPDATE;` after the server has the newer library.

### Managed PostgreSQL hosts

Penny needs PostgreSQL 18 or 19, `pg_trgm`, pgvector 0.8+, one login that can create (or owns) the `penny` schema, an administrator that can create both extensions, and session-level advisory locks (no transaction-mode pooler in front of the API). Major cloud providers advertise both extensions on their PostgreSQL services, but support for these majors and the exact pgvector version varies by provider, region and date. **This has not been verified against any specific managed host.** Before choosing one, create a test database there and check `pg_available_extensions` (above), then run a [restore drill](#restore) against it. Record what you find in your own runbook. On services where the administrator isn't a superuser, extensions are created through the provider's mechanism (often an allow-list parameter followed by `CREATE EXTENSION` as the provided admin role).

### Upgrade PostgreSQL

Moves the bundled container's volume from PostgreSQL 18 to 19 with a dump and restore. The old cluster stays in the volume until you delete it, so the volume needs free space for a second copy of the database. Take a full [backup](#back-up) first and keep `PENNY_POSTGRES_IMAGE` unset.

With the **old** `compose.yaml` still in place, stop the writers, dump, and set the old cluster aside:

```sh
umask 077
penny stop web api
penny exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --schema=penny --format=custom' > penny-pg18.dump
penny exec -T postgres pg_restore --list < penny-pg18.dump > /dev/null && echo "dump is readable"
penny stop postgres
penny run --rm --no-deps -T --entrypoint sh postgres -c 'mkdir /var/lib/postgresql/old && mv /var/lib/postgresql/18 /var/lib/postgresql/old/18'
```

Then switch to the new `compose.yaml` and restore into the new, empty cluster:

```sh
penny up -d --wait postgres
penny exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" --set=ON_ERROR_STOP=1 -c "CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public; CREATE EXTENSION IF NOT EXISTS vector SCHEMA public;"'
penny exec -T postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --no-privileges --exit-on-error' < penny-pg18.dump
penny exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c ANALYZE'
penny up -d --wait
```

The new cluster has one login, `PENNY_DB_USER` with `PENNY_DB_PASSWORD`; roles you created yourself are not in the dump. Check `/api/ready`, sign in and open a ledger. Once verified, delete the old cluster and the dump:

```sh
penny exec postgres rm -r /var/lib/postgresql/old
```

**To go back** before that, run `penny down`, restore the old `compose.yaml` (or set `PENNY_POSTGRES_IMAGE`), and swap the directories; writes accepted on 19 are lost:

```sh
penny run --rm --no-deps -T --entrypoint sh postgres -c 'cd /var/lib/postgresql && mv 19 old/19 && mv old/18 18'
penny up -d --wait
```

### Version and upgrade policy

- **PostgreSQL major:** 18 or 19; the bundled image runs 19. The startup migration, `migrate` and readiness reject other majors. A Penny release will announce support for a newer major; until then, don't upgrade past 19.
- **PostgreSQL minor:** the bundled image is pinned by digest and moves only in a Penny release (the release notes say so). On an external server, apply minor releases as your provider recommends; they need no Penny change.
- **Major upgrade:** for the bundled container, see [Upgrade PostgreSQL](#upgrade-postgresql). On an external server, take a backup, run a [restore drill](#restore) on the new major, then either `pg_dump`/`pg_restore` into a new cluster or `pg_upgrade` it. Update `PENNY_DB_*`, start the API (it migrates), and verify readiness. Keep the old cluster read-only until verified.
- **Penny releases:** forward-only. Any v2 release migrates any earlier v2 database, and no release downgrades. Deploy exact image tags and keep the previous tags and the pre-upgrade backup until the new release is verified ([upgrade](deployment.md#upgrade)).

### Secret rotation

- **Database password:** change it in PostgreSQL first: `penny exec postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'`, then `\password <PENNY_DB_USER>` (it prompts, so the password stays off the command line and out of the server log; on an external server, connect as that login or an administrator). Then set `PENNY_DB_PASSWORD` in `deploy/.env` and run `penny up -d --wait`, which recreates `api`. The image reads `PENNY_DB_PASSWORD` only on first initialization, so changing `.env` alone locks the API out. Existing pooled connections keep working until they close.
- **Administrator password** (external servers, or the `postgres` superuser of an upgraded install): `\password postgres` as that administrator.
- **Receipt master key:** not rotatable by design. Every receipt's key is derived from it. Protect and back it up.
- **APNs key or OIDC client secret:** replace the value in `api.env` and recreate `api`.

## Write reconciliation after a rollback

Restoring a backup discards everything written after it. Rolling forward is preferred. If you must roll back across a migration or recover from a bad release:

1. **Freeze writes** (stop `web` and `api`) and take a dump of the current database ("post-incident dump") plus the receipt volume, even if the data is suspect.
2. **Restore** the last good backup ([restore](#restore)) with the matching images.
3. **Find what was lost.** Restore the post-incident dump into a scratch database (`createdb penny_incident`, `pg_restore --no-owner --no-privileges`) and compare against the restored database by time: `household_audit.created_at` lists every shared-expense, reimbursement and membership change; `ledgers.revision` shows which personal ledgers changed; `receipts.created_at`, `users.created_at` and `sessions.created_at` show new receipts, accounts and sign-ins.
4. **Reconcile.** Personal ledgers: the apps keep their own copy. A device that saved after the backup expects a newer revision than the restored one, so its next save gets 409 ([ledger sync](../reference/ledger.md)); tell affected users to check their recent personal entries after the app resyncs. Shared expenses and reimbursements: re-enter them from the audit history in the scratch database (as the users involved, or with their agreement). New accounts and receipts: affected users sign up or upload again. There is no automatic merge.
5. **Tell users** the window of lost writes. Drop the scratch database once reconciled, and keep the post-incident dump through your retention period.

## Failure runbooks

### PostgreSQL is down or unreachable

`/api/ready` returns 503 "Database is unavailable", `/api/health` stays 200, requests that need the database fail with 503, and the workers retry on their next poll. Check `penny ps`, `penny logs postgres`, disk space on the PostgreSQL volume, credentials (a `PENNY_DB_PASSWORD` in `.env` that no longer matches the database), and TLS settings for an external server. An API that starts while the database is unreachable waits up to 5 minutes to migrate, then exits, and Compose restarts it. When the database returns, readiness recovers on its own without a restart (tested by the smoke suite).

### Receipt volume not writable or full

Readiness reports `receipt-storage` or `disk-space`, and uploads fail. The volume must be owned by uid 1654 with mode 0700. Repair it with a one-off root container that gets back only the ownership capabilities: `penny run --rm --no-deps --user 0 --cap-add CHOWN --cap-add FOWNER --cap-add DAC_OVERRIDE --entrypoint sh api -c 'chown -R 1654:1654 /var/lib/penny/receipts && chmod 0700 /var/lib/penny/receipts'`. For a bind mount instead of the named volume, `chown 1654:1654` the host directory. Free or grow space, then readiness recovers without a restart.

### Database privileges missing

Readiness reports `permissions`, or the API exits on startup with a SQLSTATE such as `42501` (insufficient privilege): the API's login does not own schema `penny` or its objects, typically after a restore as another user. As an administrator, in Penny's database: `ALTER SCHEMA penny OWNER TO <login>;` and `REASSIGN OWNED BY <previous owner> TO <login>;`, then `penny up -d --wait`.

### Extension missing

The API exits on startup with "…extensions are missing and the database user cannot create them. Create them as an administrator…" (with `Database__MigrateOnStartup=false`, `migrate` refuses and readiness reports `search-extensions`). Create the extensions as an administrator ([extensions](#extensions)) and start the API again. If an extension was dropped with `CASCADE`, the search indexes that depend on it were dropped too and are not recreated by the migration: [restore](#restore) the last backup. Never `DROP EXTENSION … CASCADE` on a live database.

### Migration failed

The API exits non-zero before it serves, Compose restarts it, and `penny up -d --wait` reports `api` unhealthy. `penny logs api` shows `Database migration failed on startup:` with a redacted reason: the exception type, then Penny's own message (the PostgreSQL version, missing extensions, a newer schema than this build, the migration lock, a missing or invalid connection setting), the PostgreSQL error code with its condition name (for example `PostgresException: SQLSTATE 28P01 (invalid_password)` for a wrong password, `42501 (insufficient_privilege)` for a login that may not create the schema), or Npgsql's connection error. Server message texts, credentials and row values are never logged. The `migrate` command prints the same reason after `Database migration failed:`. The database being unreachable or the lock held by another run is logged as `Waiting to migrate the database` and fails only after 5 minutes. Fix the cause and `penny up -d --wait` again; completed migrations are recorded and not repeated. A failed migration's own transaction is rolled back, so the previous schema stays in place.
