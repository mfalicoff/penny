# Full-stack test environment and shared fixtures (MAZ-62)

One command starts a disposable environment: a pinned PostgreSQL 18 container (pg_trgm and pgvector), its own database, and the real .NET API built from this checkout, which migrates that database on startup. Browser (MAZ-95) and simulator (MAZ-81) runners point at it, seed deterministic data, move the server clock, inject failures and tear it down. The same seeds and language-neutral fixtures are consumed by the TypeScript, C# and Swift suites.

Code: `scripts/test-env/` (runner, seeder, local OIDC provider), `apps/web/scripts/fixtures/generate-golden.ts`, `apps/backend/src/Penny.Backend.Api/Testing/` (test controls) and `Persistence/Testing/TestDataReset.cs`, `contracts/fixtures/`, `contracts/swift/`. Tests: `apps/web/tests/domain/golden-fixtures.test.ts`, `scripts/tests/test-env.test.ts`, `scripts/tests/fullstack/environment.test.mjs`, `UnitTests/Contracts/GoldenFixtureTests`, `UnitTests/Configuration/TestControlOptionsTests` and `FaultRegistryTests`, `IntegrationTests/Http/TestControlsTests`, `IntegrationTests/Contracts/FullStackSeedTests`, `contracts/swift/Tests`.

## Prerequisites

Docker or Podman, the pinned .NET SDK, Node 26 and the search model, as for the backend ([README](../../apps/backend/README.md)):

```sh
npm ci
node apps/backend/development/download-model.mjs
bash apps/backend/dotnet.sh restore Penny.Backend.slnx --locked-mode
```

No `apps/backend/.env` is needed or read: every run generates its own passwords, control token and receipt key. Podman users can set `PENNY_CONTAINER_CLI=podman` (the runner otherwise tries `docker`, then `podman`).

### Without a container runtime

Where Linux containers are unavailable (GitHub-hosted macOS runners), `PENNY_POSTGRES=native` replaces the container with a private PostgreSQL 18 cluster per run. Its binaries come from the flake, not the dev shell, so entering the project never fetches a database:

```bash
nix build .#test-postgres --out-link .cache/test-postgres   # PostgreSQL 18 with pg_trgm and pgvector
export PENNY_POSTGRES=native PENNY_POSTGRES_BIN="$PWD/.cache/test-postgres/bin"
node scripts/test-env/penny-env.mjs up
```

Each run `initdb`s a cluster in `.cache/test-env/<id>/pgdata` (random admin password, scram authentication, loopback TCP only, no Unix socket, durability off like the container's tmpfs), creates the database (the API creates the schema and extensions on startup, as in Compose), and `down` stops it with `pg_ctl` and deletes it. It still never connects to a server it did not create. Any PostgreSQL 18 with pgvector 0.8 or later works through `PENNY_POSTGRES_BIN` (or `pg_config` on `PATH`). The flake's `test-postgres` pins pgvector to the reference image's version (0.8.7) rather than taking nixpkgs', which can trail it; change `flake.nix`, `apps/backend/compose.yaml` and `DatabaseSchema.cs` together. The container stays the reference for backend CI.

## One command

```sh
# Start, seed, run a command against it, collect artifacts, always tear down:
node scripts/test-env/penny-env.mjs run --seed searchable-household -- npx playwright test
# Or keep an environment up while you work:
node scripts/test-env/penny-env.mjs up --seed searchable-household
node scripts/test-env/penny-env.mjs status
node scripts/test-env/penny-env.mjs down
```

`up` prints the run id, API URL, certificate, web port and state file; `run` exports `PENNY_TEST_RUN`, `PENNY_API_URL`, `PENNY_TEST_TOKEN`, `PENNY_WEB_PORT`, `PENNY_API_CERTIFICATE` and `NODE_EXTRA_CA_CERTS` (and `PENNY_OIDC_ISSUER` and `PENNY_OIDC_CERTIFICATE` with `--oidc`) to the command and exits with its status. Options: `--seed NAME`, `--host 0.0.0.0` (listen on every interface), `--port N` (API), `--web-port N`, `--origins a,b` (browser origins allowed by CORS), `--oidc`, `--oidc-providers` (`--oidc` plus providers listed as Apple and Google, below), `--oidc-brands-only` (with `--oidc-providers`: Apple and Google without the `sso` provider), `--telemetry` (`/api/info` offers the iOS app crash and performance reports, MAZ-129; the API forwards what it accepts to a closed loopback port, so it is dropped), `--rates` (exchange rates on from synthetic cached quotes, nothing fetched; [below](#exchange-rates)), `--http` (plain HTTP API), `--no-build` (reuse the Release build), `--no-worker` (no shared recurrence worker), `--run-id ID`, `--keep` (`run` only: leave it up). Other commands act on the most recent environment unless `--run-id` is given: `env` (print exports), `reset`, `clock <ISO>|reset`, `fault '<json>'|clear`, `user [label]`, `seed <scenario>`, `artifacts [dir]`, `down [--all]`.

Each run gets a random id (`r` + 10 hex), container `penny-test-<id>` labeled `penny.test-run=<id>` (and `penny-test-<id>-render` with `--email`), database `penny_test_<id>` on tmpfs (no volume), random free loopback ports for PostgreSQL, the API, the web origin and the OIDC provider, its own throwaway certificate, and `.cache/test-env/<id>/` (mode 0700; `env.json` and `tls/` 0600) for state and logs. Concurrent runs, including several dev sessions or parallel CI jobs on one machine, never share a database, port, certificate, token or receipt directory, with no flags (MAZ-265; `scripts/tests/fullstack/environment.test.mjs` starts two `up` runs side by side). Commands without `--run-id` act on the most recent run of this checkout (`.cache/test-env/current`), so a session sharing a checkout passes `--run-id`.

### Ports and HTTPS

The API serves HTTPS on `https://127.0.0.1:<port>` with a certificate made per run by `scripts/test-env/tls.mjs` (Node crypto; RSA 2048, 30 days, `127.0.0.1` and `localhost`, server authentication, a unique name per run). Its key stays in `.cache/test-env/<id>/tls/` and is never exported or collected. Runners trust the certificate, not every certificate: the runner process itself through `tls.setDefaultCACertificates` (Node 24.5+), child Node processes (Playwright, `vite preview`'s proxy, seed scripts) and the Email Worker's workerd through `NODE_EXTRA_CA_CERTS` (a bundle of the run's certificate and any bundle you already set), and simulators through `PENNY_API_CERTIFICATE`, which `apps/ios/scripts/ios.sh ui-test` adds as a root certificate. `--oidc` uses the same certificate for the provider. `--http` serves plain HTTP instead, for a physical device that can't trust the certificate.

The run also picks a free web port (`PENNY_WEB_PORT`, or `--web-port`): it allows `http://localhost:<port>` and `http://127.0.0.1:<port>` as origins (next to the dev server's default 4173) and registers `/auth/callback` on both as OIDC redirect URIs. Vite and Playwright serve there strictly, so a web run never reuses another session's server.

Startup: create the container, wait for TCP readiness, start the API (`ASPNETCORE_ENVIRONMENT=Testing`, connected as the disposable cluster's administrator, so it creates the schema and extensions and applies migrations on startup; generous rate limits, recurrence and embedding workers on, reference exchange rate fetching off (`ExchangeRates__Enabled=false`, MAZ-151: no request to the ECB, so `GET /api/rates` answers `enabled: false` and the apps ask for rates; `--rates` changes this, [below](#exchange-rates)), and `Legal__PrivacyPolicyUrl` set to a placeholder `https://penny.example.com/privacy` so the privacy link shows) and wait for `/api/ready`. If any step fails, everything created so far is removed before the error is reported (with the last API log lines), and an API that exits during startup is detected immediately.

### Exchange rates

`--rates` (MAZ-151) gives a run working exchange rates without the network: the API starts with `ExchangeRates__Enabled=true` and `ExchangeRates__Worker=false` (it never fetches from the ECB), and once it has migrated, the runner inserts synthetic ECB-style rows into `penny.exchange_rates`: per-euro quotes for every Monday–Friday of the 60 days ending today (UTC), for AUD, BRL, CAD, CHF, CNY, CZK, DKK, GBP, HKD, INR, JPY, KRW, MXN, NOK, NZD, PLN, SEK, SGD, USD and ZAR. The quotes are made up: each drifts within ±1.5% of a fixed level by a pattern of its date and currency, so the same date always gives the same rows and consecutive days differ. `GET /api/rates` then answers `enabled: true` with cross rates for any of these (and EUR), a date after the last weekday is provisional, and shared expenses carry each member's `home` amounts.

```sh
node scripts/test-env/penny-env.mjs up --rates --seed searchable-household
node scripts/test-env/penny-env.mjs run --rates -- npx playwright test
```

`up` prints `rates: {currencies, from, to}`. The rows are inserted as the cluster's administrator (`psql` in the container, or the native cluster's `psql`), in one idempotent `INSERT … ON CONFLICT DO NOTHING`. `reset` keeps them: the test reset deletes product rows only, and the rate cache is shared reference data. Code: `scripts/test-env/rates.mjs`; tests: `scripts/tests/test-env.test.ts`.

## Simulators and devices

| Runner | API URL |
| --- | --- |
| Browser on this machine | Through Vite's proxy to `PENNY_API_URL` (`https://127.0.0.1:<port>`), served on `PENNY_WEB_PORT`; add another origin with `--origins` if it is not one of the defaults (`localhost`/`127.0.0.1` on 4173 and the run's web port) |
| iOS Simulator | Same URL: the simulator shares the host's loopback |
| Physical device or another machine | `--host 0.0.0.0 --http`, then `http://<host LAN address>:<port>` (the certificate names only loopback). Only on a trusted network: the API has test controls |

`apps/ios/scripts/ios.sh ui-test` starts this environment with `--oidc` around the XCUITest plans and trusts the run's certificate (`PENNY_API_CERTIFICATE`, which the provider shares) on each simulator ([native UI tests](../ios/ui-tests.md)), so the app sees a verified HTTPS server. Running the UI tests from Xcode against an environment you started yourself, trust it first: `xcrun simctl keychain booted add-root-cert <apiCertificate>`, using the path `up` prints.

## Seeding, users and reset

`contracts/fixtures/full-stack-seeds.json` holds the scenarios. Steps are HTTP actions (`ledger`, `rename`, `linkTrip` (sets a personal trip's `sharedHouseholdId` to a shared trip), `createHousehold`, `createTrip`, `invite`, `join`, `expense`, `reimburse`, `leave`, `sharedRecurring`, `clock`) with references such as `$user:alex`, `$household:maison` and `$expense:hydro`. `scripts/test-env/seed.mjs` runs them over HTTP against the environment and pins its clock; `FullStackSeedTests` runs the same file through the C# host. Users are registered per run as `<alias>.<run id>@penny.test` with random passwords; sessions are refreshed after each clock move, because sessions last 30 days of server time. `seed` writes the resulting aliases, ids and sessions to `.cache/test-env/<id>/seed-<scenario>.json` (0600) for runners.

| Scenario | Contents |
| --- | --- |
| `empty` | One new account, default ledger, no households |
| `searchable-household` | Two personal ledgers with duplicate titles, precomposed and decomposed accents, CJK and emoji titles, Unicode notes, a category and an account renamed after their entries were written, a personal trip and a paused rule; household Maison with three members, an exact split with a zero share, cam settling September and leaving (revoked membership, retained history), an unsettled October, a scheduled shared rule; shared trip Lisbon. `searchExpectations` publish ordered keys, match tiers and must-not-see keys per viewer; `pendingEdits` publish unsynced local changes and the local search results they give |
| `future-income` | One person (dana) in Toronto at 02:30 UTC on Oct 16, still Oct 15 locally: October income dated today, tomorrow and later, a future-dated expense and a scheduled pay rule, for the recorded versus projected split (MAZ-136, `redesign-states.json` `dana-2026-10`) |

`POST /api/test/users` (or `user [label]`) creates a ready account (`{userId, email, password, token}`) for tests that do not need a scenario. `POST /api/test/reset` deletes every product row (children first, in foreign-key order from the EF model), keeps migration history and the exchange rate cache, unpins the clock and clears faults.

## Test controls

The API exposes `/api/test/*` only when `TestControls__Enabled=true`. Every request needs `X-Penny-Test-Token` (the run's random 64-hex token, compared in constant time); the routes are not in `contracts/openapi.json` or the generated OpenAPI document.

| Control | Request |
| --- | --- |
| State | `GET /api/test/state` → `{environment, now, clockPinned, faults}` |
| Clock | `PUT /api/test/clock {"now": "2026-10-15T12:00:00Z"}` pins the server `TimeProvider` (sessions, join days, month cutoffs, due rules, audit and created instants); `DELETE` returns to system time. Pinned time does not advance, so writes share one instant and same-day ties fall to ids |
| Faults | `PUT /api/test/faults {"rules": [{"method": "PUT", "pathPrefix": "/api/ledger", "status": 503, "times": 1}]}`. Fields: `target` (`http`, default, or `push`), `method`, `pathPrefix`, `status` (400–599), `delayMs` (≤ 30,000), `abort` (drop the connection), `times` (default: until cleared). Rules apply in order, before routing; `/api/test/*` is never faulted. `DELETE` clears them |
| Users | `POST /api/test/users {"label": "web"}`. The account's email is verified unless the body has `"unverified": true` (MAZ-172) |
| Email verified | `POST /api/test/email-verified {"email": "…"}` marks an account's email verified, as accounts that existed before email verification are (MAZ-172). Seeds call it for every account they register |
| Reset | `POST /api/test/reset` |

`push` rules apply to the MAZ-61 delivery worker, which consults the same registry before each APNs call: `method` `apns` (or any when unset), `abort` answers the call with a network retry, `status` 410 with an invalid token, 429/5xx with a retry and other 4xx with a permanent failure ([push](push.md#test-controls)).

### Production safety

- Off unless explicitly enabled; when off the controller is removed from MVC and the fault middleware is not registered, so `/api/test/*` is an unknown route (401 anonymous, 404 signed in).
- The host refuses to start with controls enabled in the `Production` environment, without a 32+ character token, or when `ConnectionStrings__Postgres` names a database outside `TestControls__DatabasePrefix` (default and minimum `penny_test`).
- Reset re-checks the connected database name and refuses anything outside the prefix.
- The runner never accepts a connection string: it only talks to the container or native cluster it created. Fixtures contain only synthetic `.test` data; the runner writes no secrets to artifacts.

Tests: `TestControlOptionsTests`, `FaultRegistryTests`, `TestControlsTests` (absent when disabled, refused in Production, token, clock reaching sessions, exact fault counts under concurrency, aborts, invalid rules, reset and the prefix guard).

## Local OIDC provider

`--oidc` starts `scripts/test-env/oidc-provider.mjs` on `https://127.0.0.1:<port>` with the run's certificate (above), an RS256 key, discovery, JWKS, an auto-approving `/authorize` (S256 PKCE required; `login_hint` chooses the subject, email `<subject>@penny.test`) and `/token`. The API is configured with client `penny-test`, redirect URIs `/auth/callback` on `localhost` and `127.0.0.1` at 4173 and at the run's web port, and `penny://auth/callback`, and `TestControls__OidcCertificate`, which makes its provider client trust exactly that certificate (by SHA-256) in addition to normal validation. `PUT /control` on the provider (same token) sets `{"emailVerified": false}` or `{"fail": "token"|"authorize"}`.

`--oidc-providers` (MAZ-170) starts two more of these providers and configures them as `Oidc__Providers__apple__*` and `Oidc__Providers__google__*`, labelled Apple and Google with their icons, ordered before the single-provider `sso` (`Oidc__Order`). Each has its own issuer, so an account belongs to exactly one of them and Settings › Profile names it. They sign in like the `sso` provider: Apple's generated client secret, form_post relay and native sign-in need Apple's own issuer, so the backend's `OidcProvidersTests` cover those. The `PUT /control` above applies to the `sso` provider only. `--oidc-brands-only` leaves the `sso` provider out, so only Apple and Google are listed (the `iphone-create-account-providers` card's server); `PENNY_OIDC_ISSUER` is then not exported and the single sign-on journeys skip.

Browsers must ignore HTTPS errors for the provider origin (Playwright `ignoreHTTPSErrors`). The iOS Simulator needs the certificate trusted: `xcrun simctl keychain booted add-root-cert <certificate.pem>`, using the `apiCertificate` path that `up` prints. ID tokens use real time because token lifetime validation does not use the pinned clock.

## Emailed receipts end to end

`--email` (MAZ-184) adds the whole receipt-email path to an environment:
- `penny-render`, from the image and flags pinned in `deploy/compose.yaml`, read-only and without capabilities;
- the API with `InboundMail__*` on and a throwaway webhook secret;
- the real Cloudflare Email Worker (`apps/email-worker`) under `wrangler dev` (workerd), pointed at that API.

Runners get the Worker's URL as `PENNY_EMAIL_WORKER` (`penny-env env`), so the iOS UI tests deliver mail the same way (`PENNY_STACK_EMAIL=1`, [native UI tests](../ios/ui-tests.md)).

`mail` hands a raw message to the Worker through wrangler's local email handler, exactly as Cloudflare Email Routing would, and prints the Worker's answer (accepted, or the SMTP reject reason).

```sh
npm --prefix apps/email-worker ci          # once: wrangler and workerd
node scripts/test-env/penny-env.mjs up --email
# create an address in the web app or with POST /api/receipt-email, then:
node scripts/test-env/penny-env.mjs mail --to r-…@receipts.penny.test --subject "Order 1042" --attach invoice.pdf
node scripts/test-env/penny-env.mjs mail --to r-…@receipts.penny.test --eml forwarded.eml
```

It also needs Docker or Podman (for penny-render) and poppler, libvips and Tesseract on the host (the inbound mail worker checks them at startup). `scripts/tests/fullstack/email.test.mjs` runs the same path in the full-stack suite: a Worker reject for an unknown address, delivery with plus-addressing, the rendered email PDF and the attachment in the inbox, a normal ledger save that attaches it, then Done. Sender verification stays "not verified" locally, because only Cloudflare's ingress adds the ARC result Penny trusts.

## Outgoing email under the Aspire AppHost

The Aspire AppHost (`apps/backend/src/Penny.Backend.AppHost`, see [apps/backend/README.md](../../apps/backend/README.md#run-the-whole-stack-with-aspire-maz-138)) runs [Mailpit](https://mailpit.axllent.org) as a local SMTP server and points the API's `Email__*` settings at it, so password reset and invitation emails can be tried without a real mail provider. Open **Mailpit (inbox)** from the Aspire dashboard, request a reset (**Forgot password?** on the web sign-in page) or send a household or trip invitation by email, and read the message there. Nothing leaves the machine, and Mailpit keeps messages only until its container stops.

## Golden fixtures

| Fixture | Contents | Consumers |
| --- | --- | --- |
| `money.json` | Client amount parsing, personal shares, stored total/share bounds | TS, C# (bounds through `LedgerReader`), Swift decoding |
| `recurrence.json` | Next occurrence (short months, leap years, year end, DST weeks) and 12-step anchored sequences | TS, C# `RecurringDates`, Swift decoding |
| `merge-conflicts.json` | Three-way offline merge (`apps/web/src/domain/merge.ts`) | TS, Swift decoding; the server never merges (it returns 409) |
| `full-stack-seeds.json` | Scenarios, search expectations, pending edits | TS (structure, pending local search), the seeder, C# `FullStackSeedTests`, Swift decoding |
| `redesign-states.json` | Data state for each of the 82 redesign cards (scenario, alias, view, appearances, faults, stale write) and recorded/projected totals | TS (coverage, totals recomputed from the seed), C# (stale payment 409, totals from the API), Swift decoding |
| `manifest.json` | SHA-256 and consumers of every fixture | TS, C#, Swift |

`money`, `recurrence` and `merge-conflicts` are generated from the reference TypeScript rules (`apps/web/src/domain`) by `npm --prefix apps/web run fixtures:generate`; `npm --prefix apps/web run fixtures:check` (CI) fails if any generated file or the manifest is stale. Generation reads no clock, randomness or locale; the TS suite regenerates under UTC+14, UTC−3:30 and Lord Howe and compares bytes. Hand-written fixtures are covered by the manifest hash, so an edit must regenerate the manifest, which every language checks. All consumers decode into strict typed models (zod `strictObject`, `System.Text.Json` with unmapped members disallowed and required members enforced, Swift `Codable` with a re-encode comparison), so an unknown, missing or mistyped field fails everywhere. `FullStackSeedTests` also seeds the scenario twice and compares normalized ledgers and projections.

The Swift package (`contracts/swift`, Swift 6, no dependencies) supplies the models, loader and hashes; behavior assertions are added by MAZ-70 (ledger, recurrence, reports and local search: `apps/ios/Packages/PennyKit/Tests/PennyDomainTests`, [ledger rules](../ios/ledger-domain.md#fixtures)), 71 (sync), 73 (search) and 75 (shared money) as they port the rules.

## Redesign specimens

`redesign-states.json` maps all 82 cards of `contracts/design-baseline.json` (ids such as `iphone-home`, `ipad-home`, `web-home`) to a scenario and alias, the view at the scenario clock (2026-10-15), and the appearances to capture: light and dark, except the two cards drawn in dark (`iphone-home-dark` and the `iphone-receipt` viewer), which pin it. Financial cards reference the `alex-2026-10` totals (recorded 1,265.90 spending, 500.00 investment; projected adds the 2026-10-20 shared Streaming share and the 2026-10-31 Gym rule). Failure states: `iphone-offline` (abort every request), `iphone-save-error`/`iphone-saved-toast` (one 503 on `PUT /api/ledger`, then success), `iphone-payment-stale` (a second device repeats a share payment with the revision it read: 201 then `409 Expense changed. Refresh and try again.`). Client-only states (signed-out server and account screens, and the `static` foundations card) have no scenario; `iphone-receipt` waits for a seeded receipt (MAZ-78/94). The card captures (`ios.sh ui-test cards`, `npm run test:e2e:cards`) open these states, and the verdicts are in `contracts/visual-comparisons.json` ([visual acceptance](../design/visual-acceptance.md)).

## Artifacts and CI

`run` and the full-stack suite copy `api.log`, `postgres.log` and `environment.json` (no token or passwords) to `test-results/fullstack/<run id>/`. CI (`.github/workflows/backend.yml`) runs `fixtures:check` and `npm --prefix scripts run test:fullstack` in the `fullstack` job, always sweeps leftovers with `down --all` and uploads `test-results/fullstack/`; `.github/workflows/web.yml` runs the browser specs `apps/web/e2e/*.real.spec.ts` in one environment per engine (Chromium, Firefox, WebKit) through `npm run test:e2e:real` in `apps/web` and uploads the Playwright evidence with these logs ([browser tests](../../apps/web/README.md#browser-tests)); the `swift-contracts` job runs `swift test --package-path contracts/swift` in the digest-pinned `swift:6.2-noble` image. Reproduce locally with the same commands; for the Swift job without a Mac:

```sh
podman run --rm -v "$PWD/contracts:/work/contracts:ro,z" -w /work/contracts/swift \
  --tmpfs /work/contracts/swift/.build:exec docker.io/library/swift:6.2-noble swift test
```

`down --all` removes every environment: those with state (stopping their API) and any container labeled `penny.test-run`, for runs whose state directory was lost. An API process whose state directory was deleted by hand is not tracked; stop it yourself.

## Limitations

- `contracts/swift` consumes fixtures by strict decoding and hashes only; behavior checks live in the iOS packages.
- Receipts are not seeded. `push` faults reach the delivery worker only when it runs in the environment (`Push__Worker`, on by default); real APNs calls are made only for devices a run registers.
- Pinned time is frozen (no ticking clock); scenarios avoid same-day ties that would depend on generated ids.
