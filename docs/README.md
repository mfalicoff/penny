# Penny documentation

[Back to the app showcase](../README.md)

Each folder holds one kind of document:

| Folder | What's in it |
| --- | --- |
| [`self-hosting/`](self-hosting/) | Installing, configuring, operating and monitoring a server |
| [`development/`](development/) | Local setup, testing, acceptance and releases |
| [`product/`](product/) | How the app behaves, for people using it |
| [`ios/`](ios/) | The native iPhone and iPad app, area by area |
| [`web/`](web/) | The browser app's offline sync and receipts |
| [`reference/`](reference/) | The .NET API and shared rules, area by area |
| [`plans/`](plans/) | Proposed features that aren't built yet |
| [`design/`](design/) | The redesign card baseline and visual acceptance |
| [`screenshots/`](screenshots/) | Images for the showcase README |

## Self-hosting

- [Self-hosting and configuration](self-hosting/deployment.md): the .NET/PostgreSQL Compose stack, reverse proxies and HTTPS, configuration, external PostgreSQL, container images, upgrades and rollback, OIDC and push notifications.
- [Self-hosting on NixOS](self-hosting/nixos.md): the flake packages and the `services.penny` / `programs.penny` NixOS module (PostgreSQL 18, migrations, the API and nginx), its options, secrets, external PostgreSQL and upgrades.
- [Operations runbook](self-hosting/operations.md): health and readiness, JSON logs and request ids, connections and disk, backup and restore drills, index and search maintenance, PostgreSQL roles, extensions and version policy, write reconciliation, and failure runbooks.
- [Quotas, shared rate limits and sign-up controls](self-hosting/quotas.md): per-account receipt storage, OCR and embedding quotas, limits on new accounts, rate limits across several API containers, and seeing usage per account (all off by default).
- [Observability with Grafana](self-hosting/observability.md): the reference Alloy, Loki, Tempo, Prometheus and Grafana stack, connecting the API and the apps, client ingest, retention, security, dashboards, alerts and following a user-reported error end to end.

## Using Penny

- [App behavior and limits](product/app-guide.md): personal-share calculations, payment accounts, households, trips, reimbursements, offline sync, recurrence, and ledger upgrades.

## Development and release

- [Development](development/setup.md): local web setup, Nix/direnv, dependency updates, pointers to the iOS, web and backend app setup, and the source layout.
- [Testing strategy](development/testing.md): test ownership, root and per-app commands, coverage, browser and native setup pointers, and CI policy.
- [Browser and cross-client acceptance](development/acceptance.md): the acceptance matrix by feature, real .NET/PostgreSQL and cross-client journeys, simulator and browser runner commands, accessibility, responsive and performance results, known gaps and device-only exclusions (MAZ-96).
- [Agent pipeline](development/agents/README.md): how Claude Code picks up Linear issues, routes iOS work to the Mac, reviews pull requests and merges once CI is green.
- [Releases](development/releases.md): semantic versioning, version checks, release commands, Git tags, and native build counters.

## Architecture and API reference

- [Architecture decisions](reference/architecture.md): SwiftUI/TanStack/.NET boundaries, calculation and conflict ownership, and redesign scope.
- [API reference](reference/api-reference.md): the wire contract in `contracts/openapi.json`, transport, identity, errors and revision rules. The other files in [`reference/`](reference/) document each area of the .NET API: authentication, ledger, households, shared expenses, recurrence, settlement, receipts, push, search, PostgreSQL storage, the shared TypeScript domain rules, the redesign baseline and the full-stack test environment. [Legacy compatibility](reference/legacy-compatibility.md) records what was kept, simplified or replaced from the Node-era API after the cutover (MAZ-131).
- [Exchange rates](reference/exchange-rates.md): the European Central Bank reference rates the server fetches and caches for entries in other currencies (MAZ-151), `GET /api/rates`, the rate rules and rounding, privacy and `ExchangeRates__Enabled=false`.
- [ASP.NET Core backend foundation](../apps/backend/README.md): pinned .NET/PostgreSQL setup, explicit migrations, readiness, real database tests and backend CI.

## iOS app

- [Native iOS app](../apps/ios/README.md): Xcode 27.2 and iOS 26 setup, simulator build and test commands, module ownership, environments, signing, App Group and upgrade continuity, and iOS CI.
- [iOS IPA and TestFlight builds](ios/ipa.md): native Xcode archive, signing, TestFlight upload and release runbook.
- [Native API client](ios/api-client.md): wire models, contract updates, server-scoped credentials, error and retry conventions, ledger, receipts and search.
- [Native sign-in and sessions](ios/authentication.md): password and single sign-on screens, the sign-in state machine, Keychain storage and accessibility, session restore, expiry and sign-out, OIDC callback setup and tests.
- [Native offline ledger and sync](ios/offline-sync.md): the per-account file format and migrations, durable saves, the three-way merge and same-field policy, sync triggers and retries, failure recovery, sign-out protection, local search reconciliation and the sync state the UI binds to.
- [Native ledger rules](ios/ledger-domain.md): PennyDomain ownership, integer-cent and calendar-date invariants, recurrence, ledger commands, recorded and projected reports, local search, fixtures and compatibility decisions.
- [Native UI tests](ios/ui-tests.md): XCUITest plans against the full-stack environment, simulator provisioning, the OS/device matrix, accessibility identifiers, launch controls, upgrade seeds, artifacts, the flaky-test policy and debugging.
- [Native QA matrix and release gates](ios/qa.md): journey coverage per parity area, the redesign card trace, accessibility audits, performance budgets, execution evidence, the device release checklist, triage and coverage gaps.
- [Native app shell](ios/shell.md): iPhone and iPad navigation and deep links, components and tokens, supported devices and accessibility, settings, the biometric app lock, the temporary demo, named states and the sync-status interface for offline sync.
- [Native entries, Activity and search](ios/entries.md): adding, editing and deleting entries, splits and investments, drafts and conflicts, Activity filters, server and on-device search, accessibility identifiers and simulator scenarios.
- [Native accounts, categories and recurring schedules](ios/organize.md): account and category forms with their removal guards, the category palette and colors outside it, schedule pages, editing, pause/resume and month ends, the reusable inline forms and the accessibility identifiers.
- [Native Home, money flow, Insights and calendar](ios/overview.md): report formulas, recorded versus projected, shared and private aggregation, what investments mean, the iPhone and iPad layouts, chart accessibility, tests and performance verification.
- [Native households and shared expenses](ios/households.md): create, invite (code, QR and `penny://join` links with the server rules), join and the camera scanner, members, shared expense splits and payer privacy, recording payments and monthly balances, history, repeating shared expenses, leave/remove/archive, online-only behavior, drafts and stale edits, and acceptance scenarios.
- [Native Home Screen widgets](ios/widgets.md): Monthly balance and Recent expenses in WidgetKit, the App Group entitlements and versioned snapshot schema, refresh, states, deep links, privacy and sign-out clearing, the design adaptation, supported families and verification.
- [Native personal and shared trips](ios/trips.md): personal and shared trips, the merged list, sharing a personal trip with its private earlier expenses, joining, travel dates that never filter, assignment and deletion, totals that never count twice, monthly settlement, identifiers and acceptance scenarios.
- [Native receipts](ios/receipts.md): the iPhone and iPad photo and file pickers, supported files, upload progress, cancel and retry, the draft, the authenticated photo and PDF viewer, sharing, temporary-file cleanup, permissions and privacy, and simulator and device verification.
- [Native household notifications](ios/notifications.md): APNs entitlement and Apple Developer setup, sandbox versus production, contextual permission, the registration lifecycle (refresh, denial, sign-out, account changes), payload validation and navigation, auth/app-lock and cross-account privacy, simulator injection versus physical-device verification.
- [Native crash and performance reports](ios/monitoring.md): the opt-in sheet and Settings › Privacy, what the app sends and never sends, MetricKit crashes and hangs, buffering before sign-in, the server's answers, why no third-party SDK, dSYM symbolication and tests.

## Web app

- [Web app foundation](../apps/web/README.md): the React/Vite/TanStack browser client, pinned versions, route and data conventions, design-kit boundaries and web CI.
- [Browser offline ledger and sync](web/offline-sync.md): the IndexedDB schema, durable saves, recovery, the shared merge and same-field policy, multi-tab coordination, sync triggers and failure states, sign-out protection, local search, the origin requirement and offline limits.
- [Browser receipts](web/receipts.md): supported files and limits, upload with progress, cancel and retry, the draft, authenticated photo and PDF preview and download, the pdf.js worker and Content-Security-Policy for deployment, receipt encryption and key configuration, and troubleshooting.

## Plans

- [Emailed receipts](plans/email-receipts.md) (MAZ-184, proposed): per-user receipt email addresses through a Cloudflare Email Worker, parsing and sandboxed PDF rendering in Penny, the receipt inbox and UX for attaching, the threat model, and implementation tasks.

## Showcase screenshots

The [README](../README.md) uses the product page's real app screens (`apps/site/src/assets`), refreshed on December 3, 2026. All of them use the apps' demo mode with made-up sample data.

- `screenshots/web-and-iphone.webp`: the product page's showcase, the web app's Insights page in a browser frame and the iPhone home (the iOS simulator capture `clips/overview-poster.webp`) in a phone frame.
- `screenshots/iphone.webp`: the iPhone home and the add entry screen (`clips/overview-poster.webp` and `clips/entries-poster.webp`) in the product page's phone frames.

To refresh them, refresh the product page's screens first ([apps/site](../apps/site/README.md)), build and serve it (`npm run build`, then `npx vite preview` in `apps/site`), and capture the showcase with Playwright at 2× in the dark appearance with reduced motion. Keep each image under about 300 KB (WebP).
