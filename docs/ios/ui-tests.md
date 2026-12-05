# Native UI tests (XCUITest, MAZ-81)

[Native app](../../apps/ios/README.md) · [Full-stack test environment](../reference/test-environment.md) · [Redesign baseline](../reference/redesign.md)

Penny's XCUITest suites drive the installed Debug app on clean iPhone and iPad simulators against the real .NET API on PostgreSQL (MAZ-62's disposable environment), with the local OIDC provider for single sign-on. Nothing mocks the business API: tests arrange data through the same HTTP API the app uses, from a "second device", and use only the environment's test controls (`/api/test/*`) to create isolated accounts, pin the server clock and inject faults.

| Path | Contents |
| --- | --- |
| `apps/ios/PennyUITests/` | The UI test target (synchronized folder). `Support/` holds the harness, one folder per suite area |
| `apps/ios/PennyUITests/Support/Stack.swift` | The stack client: environment discovery, test accounts, clock, faults, OIDC provider controls, ledger reads and writes |
| `apps/ios/PennyUITests/Support/PennyUITestCase.swift` | Base class: launch options, relaunch, screenshots, accessibility tree on failure |
| `apps/ios/PennyUITests/Support/Penny.swift` | The app driver: identifiers, waits, iPhone/iPad navigation, dialogs, system alerts |
| `apps/ios/PennyUITests/Support/ContainerSeed.swift` | State an earlier install left (upgrade rehearsals) |
| `apps/ios/TestPlans/*.xctestplan` | Smoke, Full and Screenshots plans of the **PennyUITests** scheme |
| `apps/ios/Penny/TestControls.swift`, `TestStorage.swift` | The Debug-only launch controls the tests use |
| `apps/ios/Packages/PennyKit/Sources/PennyAccessibility` | The shared accessibility identifiers |
| `apps/ios/scripts/ios.sh ui-test` | Starts the stack, creates simulators, runs a plan, collects artifacts |

## Running

```sh
apps/ios/scripts/ios.sh ui-test smoke        # the PR suite (default)
apps/ios/scripts/ios.sh ui-test full         # every journey except screenshots
apps/ios/scripts/ios.sh ui-test screenshots  # appearance and accessibility captures
apps/ios/scripts/ios.sh ui-build             # compile the app and the UI tests only
```

`ui-test` needs what the full-stack environment needs (Docker or Podman, or the [native PostgreSQL mode](../reference/test-environment.md#without-a-container-runtime); the .NET SDK, Node 24 and the search model; see [prerequisites](../reference/test-environment.md#prerequisites)) plus Xcode 27.2. Without `PENNY_API_URL` it runs `penny-env run --oidc` around itself: the environment is created, the plan runs, server logs are collected and everything is torn down, also on failure. With an environment already up (`PENNY_API_URL`, `PENNY_TEST_TOKEN` and `PENNY_TEST_RUN` exported, for example from `node scripts/test-env/penny-env.mjs env`), it uses that one.

| Variable | Effect |
| --- | --- |
| `PENNY_DEVICES` | `iphone`, `ipad` or `iphone ipad` (default): the simulators to create and run on, for `test` and `launch` too. `PENNY_UI_DEVICES`, its older name, still works |
| `PENNY_UI_ONLY` | Classes or tests, space-separated, e.g. `PennyUITests/AuthJourneyTests/test_whenPasswordIsWrong_SignIn_ShouldShowTheErrorAndKeepTheEmail` |
| `PENNY_UI_SKIP` | Classes or tests to leave out, space-separated. The nightly matrix runs Full in two shards: one with a class list in `PENNY_UI_ONLY`, the other with the same list in `PENNY_UI_SKIP`, so a new class lands in the second |
| `PENNY_RUNTIME` | A simulator runtime identifier (the OS matrix). A runtime that doesn't support the newest device type gets the newest one it does (iOS 26.0: iPhone 17 Pro) |
| `PENNY_IPHONE`, `PENNY_IPAD` | Device types, as for `ios.sh test` |
| `PENNY_STACK_BUILD=0` | Reuse the API's Release build instead of rebuilding it |
| `PENNY_STACK_OIDC_PROVIDERS=1` or `brands` | `1`: the server lists Apple and Google before its own single sign-on (`penny-env --oidc-providers`, MAZ-170): two more local OIDC providers, each with its own issuer, shown with Apple's and Google's names and icons. `brands`: Apple and Google only (`--oidc-brands-only`). The `iphone-sign-in-providers` card needs `1` and `iphone-create-account-providers` needs `brands`, each recorded as blocked otherwise; the Google sign-in journey runs with either and skips without; `iphone-sign-in` and `iphone-create-account` are blocked with it, since they show the single sign-on alone |
| `PENNY_STACK_SMTP=1` | The server sends email to an SMTP sink (`penny-env --smtp`, MAZ-124). The `iphone-forgot-password` and `iphone-invite-email` cards need it and are recorded as blocked without it; leave it off for the rest, since `iphone-sign-in` has no Forgot password |
| `PENNY_STACK_RATES=1` | The server has synthetic exchange rates for the last 60 days (`penny-env --rates`, MAZ-151): fetching is on, the worker is off, nothing reaches the network. The trip-currency cards (`TripCurrencyCardTests`) need it and are recorded as blocked without it; with it, the currency cards (`CurrencyCardTests`) use the published rate and `iphone-currency-rates-off` is recorded as blocked |
| `PENNY_STACK_TELEMETRY=1` | The server offers the app crash and performance reports (`penny-env --telemetry`, MAZ-129), forwarding them to a closed loopback port. The `iphone-monitoring-prompt` and `iphone-privacy` cards need it and are recorded as blocked without it; leave it off for the rest, since with it Home asks "Help fix problems faster?" after every fresh sign-in |
| `PENNY_STACK_EMAIL=1` | Emailed receipts end to end (`penny-env --email`, MAZ-184): penny-render and the Email Worker, whose URL the runner gets as `PENNY_EMAIL_WORKER`. The receipt inbox journeys (`ReceiptInboxJourneyTests`, MAZ-301) send a synthetic email through it and skip without it. They need what `--email` needs ([emailed receipts end to end](../reference/test-environment.md#emailed-receipts-end-to-end)) and run on real time, since the Worker signs each delivery with the real clock |
| `PENNY_UPGRADE_FROM_APP` | A previous `Penny.app`: installed and launched first, so the plan upgrades it in place |
| `PENNY_UI_STALL_SECONDS` | Seconds without xcodebuild output before a device's run counts as hung, is stopped and runs once more (default 720) |

In Xcode: start an environment with `node scripts/test-env/penny-env.mjs up --oidc`, keep it running, choose the **PennyUITests** scheme, a simulator and a test plan, and test (⌘U). The runner finds the environment through `.cache/test-env/current`. Without one, every UI test is skipped (under `ios.sh` a missing stack is a failure instead). The API and the provider are HTTPS with the run's throwaway certificate, so trust it first: `xcrun simctl keychain booted add-root-cert <apiCertificate>` from `up`'s output (`ios.sh ui-test` does this itself).

### Results

Everything lands in `test-results/ios/ui/<plan>/` (ignored by Git; CI uploads it):

| File | Contents |
| --- | --- |
| `iphone.xcresult`, `ipad.xcresult` | Result bundles: logs, failures, attachments, and what XCTest collects on a failure (UI snapshot, the app's accessibility hierarchy, the element debug descriptions, and screenshots of the failing steps; the plans set `preferredScreenCaptureFormat` to `screenshots`, so XCTest does not record the screen as video, MAZ-196) |
| `iphone-attachments/`, `ipad-attachments/` | The same attachments exported as files (`xcresulttool export attachments`) with a `manifest.json` |
| `server/` | `api.log`, `postgres.log` and `environment.json` of the run (no token or passwords) |
| `timings.json` | How long each test took and how long each device's run took (`apps/ios/scripts/ui-timings.mjs`, MAZ-163). CI also shows the table in the job summary, so a slowdown is visible before it turns into timeouts |

Named screenshots (`<device>-<appearance>-<step>`) are kept on success; XCTest's failure diagnostics (the "App UI hierarchy" text and the UI snapshot) only on failure.

## Plans and the OS/device matrix

| Plan | Contents | When | Retries |
| --- | --- | --- | --- |
| **Smoke** | `SmokeJourneyTests`: clean install opens sign-in; sign in → create → relaunch → read; Home → Add expense → Saved → Activity | Every PR that touches the app, the contracts, the backend or the test environment (`ios.yml`, job `ui-smoke`, one iPhone and one iPad runner) | None |
| **Full** | Everything except screenshots, accessibility audits and performance: smoke, lifecycle and upgrade, network failures, auth journeys, the overview journeys (`OverviewJourneyTests`, demo data, MAZ-77), notification navigation (`NotificationJourneyTests`, MAZ-79), and MAZ-82's full journeys (entries, search, organize and recurrence, sync conflicts, settings) | Nightly, on releases and on demand (`ios-ui-matrix.yml`) | One retry on failure, reported |
| **Screenshots** | `ScreenshotTests`: light and dark × default, accessibility XL text, Reduce Transparency, Reduce Motion; sign-in with keyboard and error. `AccessibilityAuditTests` (MAZ-82): Xcode accessibility audits, VoiceOver labels, keyboard-safe Add entry | Nightly, on releases and on demand | None |
| **Performance** | `PerformanceTests` (MAZ-82): cold launch, first sync, Activity, scroll and search of a 5,001-entry ledger against the budgets in [native QA](qa.md#performance-budgets) | Nightly, on releases and on demand | None |

| | Minimum OS | Current OS |
| --- | --- | --- |
| Runtime | iOS/iPadOS 26.0 (the deployment target; `xcodebuild -downloadPlatform iOS -buildVersion 26.0`) | The newest runtime the pinned Xcode supports (27.0 with Xcode 27.2; 27.1 has no device types there) |
| iPhone | Newest iPhone *N* Pro the runtime supports | same |
| iPad | Newest iPad Pro 11-inch the runtime supports | same |
| Smoke (PR) | | ✓ |
| Full, Screenshots, Performance | ✓ | ✓ |

`ios-ui-matrix.yml` runs each OS, plan and device as its own job, and Full in two class shards per device (`FULL_SHARD` in the workflow), so every job stays well inside its 120-minute limit: one device's whole Full plan took 84 minutes of tests alone on the hosted runner (MAZ-195). When a shard's timings in the job summary approach the limit, move a class from the list to the other shard.

There is no older-OS fallback to test: iOS 26 is the floor (README, minimum OS), so the Liquid Glass control layer is real on every row.

## Test environment, isolation and determinism

- **Accounts**: every test creates its own account (`POST /api/test/users`, `<label>-<n>-<random>@penny.test`, random password). Tests never share data and can run in any order; the database itself is per run.
- **Clock**: the first stack access pins the server clock to `2026-10-15T12:00:00Z` (the seeds' clock), the app's "today" to `2026-10-15` (`PENNY_TEST_TODAY`) and its "now" to that instant (`PENNY_TEST_NOW`, sent only while today is that instant's day; without it, a pinned today pins now to noon UTC that day), so the app never reads the device clock while its day is pinned and "2 min ago" and the month's payment window read as on the server. Tests that move the clock (session expiry) do so explicitly; the next test pins it again.
- **Single sign-on** tests unpin the server clock first (`Stack.unpinClock()`): the API's HTTP `Date` header is real time while the attempt's `expiresAt` follows the pinned clock, so at the pinned 2026-10-15 the app sees an already-expired attempt ("Sign-in expired"). The provider's ID tokens use real time anyway.
- **Faults**: injected with `PUT /api/test/faults` (abort or status, per method and path prefix) and always cleared in `tearDown`. Faults are global to the environment, which is why plans are not parallelized.
- **App state**: every test's first launch sets `PENNY_TEST_RESET=1`, which erases the app's defaults, App Group container, Application Support, Documents, Caches and Keychain items before anything reads them: the same state as a fresh install. `relaunch()` terminates and relaunches without it, keeping the session, the offline ledger and preferences. The runner additionally creates new simulators for every run and deletes them afterwards (MAZ-212): `penny-run <type> <pid> <checkout>`, deleted on exit, Ctrl-C or SIGTERM, so concurrent sessions on one Mac never share a device. A run that was killed outright leaves its pair behind; the next run deletes every `penny-run` device whose process is gone, and `penny-ci` devices (the older name) once they have been idle for two hours.
- **Hangs**: `ios.sh ui-test` stops xcodebuild when it prints nothing for `PENNY_UI_STALL_SECONDS` (720 by default, past XCTest's 600-second cap on one test) and runs that device's plan once more on the rebooted simulator. A plan that finished with failures is not repeated.
- **Demo data**: screenshot tests use the temporary demo (`PENNY_TEST_DEMO=1`) at the pinned date, so captures are comparable across runs.

### Launch controls

Debug-only (`#if PENNY_TEST_CONTROLS`); `ios.sh release-check` fails if any `PENNY_TEST_*` name, `TestControls`, `TestStateReset` or `ContainerSeed` reaches the Release bundle. `TestControlsTests` covers parsing and the seed.

| Variable | Effect |
| --- | --- |
| `PENNY_TEST_SERVER_URL` | Default server (the stack) |
| `PENNY_TEST_DEMO=1` | Open the demo |
| `PENNY_TEST_RESET=1` | Erase all stored state first (a fresh install) |
| `PENNY_TEST_TODAY=yyyy-MM-dd` | Pin the app's today, and its now to noon UTC that day unless `PENNY_TEST_NOW` is set |
| `PENNY_TEST_NOW=<ISO 8601 instant>` | Pin the app's now (relative times, the monthly payment window) |
| `PENNY_TEST_CONTAINER_SEED=<path>` | Apply a seed property list after the reset |
| `PENNY_TEST_REDUCE_TRANSPARENCY=1`, `PENNY_TEST_REDUCE_MOTION=1` | Force those settings for Penny's own views (system controls follow the simulator) |
| `PENNY_TEST_DISABLE_ANIMATIONS=1` | Turn animation off at the root (`UIView.setAnimationsEnabled(false)` and `transaction.disablesAnimations`), so nothing is captured mid-way. Card captures (`LaunchOptions.capture`, with Reduce Motion) and `ScreenshotTests` set it. Journey tests keep motion on and wait for state, never sleep ([motion](../design/motion.md#tests-and-captures), MAZ-287) |
| `PENNY_TEST_NOTIFICATION=<json>`, `PENNY_TEST_NOTIFICATION_ON_RESUME=<json>` | Open a notification payload (the APNs custom keys) as if tapped, at launch or on the first return from the background, through `PushNotifications.didOpen` ([native notifications](notifications.md#tests-and-verification), MAZ-79) |
| `PENNY_TEST_DEVICE_AUTH=1` | Answer the app lock's Face ID prompts with a stand-in (XCUITest cannot enroll or match biometrics): turning the lock on or off succeeds, and unlock prompts alternate cancelled and success, starting with cancelled, so each lock's own prompt leaves the lock screen up until the test taps Unlock. Only the device check is replaced (MAZ-133) |
| `PENNY_TEST_LOCK_MINUTE=<seconds>` | Length of a Lock after minute, so a test can wait out After 1 minute (MAZ-133) |
| `PENNY_TEST_SYSTEM_APPEARANCE=light\|dark` | What Appearance › System shows, so the cards that show System selected (`iphone-appearance`, `iphone-settings`, `ipad-settings`) are captured in each appearance (MAZ-172) |
| `PENNY_TEST_CAPTURES=<json>` | Apple Pay captures (`[{merchant, amount, currency, card, at}]`) run through the Capture purchase action's own work (`PennyRuntime.actions`) once an account is signed in, since the Shortcuts app can't be driven from a UI test (MAZ-291) |

Large text uses the system launch argument `-UIPreferredContentSizeCategoryName`. Appearance is set with `XCUIDevice.shared.appearance` and pinned through Penny's own setting (a `penny.appearance` seed), because the device setting alone did not restyle a freshly launched app on the iOS 27.0 simulator.

### Install, upgrade, relaunch, network and permissions

- **Clean install**: a fresh simulator per run, and `PENNY_TEST_RESET` per test.
- **Upgrade (seeded state)**: `ContainerSeed` writes standard and App Group defaults and files into the containers before launch (`LifecycleTests`), standing in for what an older build stored.
- **Upgrade (real binary)**: `PENNY_UPGRADE_FROM_APP=<previous Penny.app>` installs and runs the previous build on each simulator first; the plan's install is then an in-place upgrade and `LifecycleTests` checks the launch without a reset. Without it that test is skipped.
- **Terminate/relaunch**: `relaunch()`.
- **Network failure**: server faults (`FaultRule.offline(prefix)` drops connections) rather than simulator network changes, so failures are exact and repeatable.
- **Permissions and pickers**: `Penny.acceptSystemAlert(_:)` answers system prompts from SpringBoard or the app; `XCUIApplication.resetAuthorizationStatus(for:)` resets a protected resource before a test. Besides Face ID, the household invite scanner asks for the camera (MAZ-75; `HouseholdJourneyTests` resets it and answers the prompt if one appears; the simulator has no camera, so the test sees the no-camera state). The receipt pickers (MAZ-78) run out of process and need no permission. `prepare_ui_device` (`ios.sh`) seeds every simulator with synthetic receipt files: the photo with `xcrun simctl addmedia`, the PDFs and refused files into Files › On My iPhone/iPad ([native receipts](receipts.md#fixtures)). Missing Node or Files storage stops `ui-test`, and missing fixtures fail the receipt journeys rather than skipping them.

## Journeys

| Suite | Test | Plan |
| --- | --- | --- |
| `SmokeJourneyTests` | Clean install opens sign-in for the test server | Smoke |
| | Sign in (password) → change currency (a ledger write, confirmed on the server) → second device adds an entry through the API → terminate and relaunch (session restored, no sign-in) → read the entry in Activity and the currency in Settings | Smoke |
| | Home → Add expense → Saved → Activity: the write reaches the API with its amount and kind, and Activity lists it | Smoke |
| `LifecycleTests` | Seeded earlier-install state is kept; upgrade over a previous build; relaunch keeps the session, a reset (reinstall) does not | Full |
| `NetworkFailureTests` | Offline write is saved, marked waiting, survives a relaunch and syncs when the server returns; a dropped sign-in keeps the input and succeeds on retry | Full |
| `AuthJourneyTests` | Wrong password keeps the email; account creation; SSO success and cancellation (local OIDC provider); session expiry by moving the server clock past 30 days, with the email kept; sign-out with a pending change asks and syncs first; account switching hides the previous account's entries | Full |
| `HouseholdJourneyTests` | A join link over Settings › Currency (the iPad column, the iPhone sheet) closes Settings, then opens the join sheet. Two people on the real API (MAZ-75): create, invite (code, QR, countdown), join with the code, an equal split stored as $45/$45 without the payer's account, the other member's share payment shown as Repaid, a concurrent edit refused with Review latest, the creator refused when leaving; `penny://join` links for this server, another server and a malformed one; the scanner without a camera keeping typed entry, and an expired code; a shared schedule tapped on Recurring opening its household with the schedule's form ([native households](households.md#acceptance-scenarios)) | Full |
| `TripJourneyTests` | Two people on the real API (MAZ-76): a personal trip with an earlier expense is shared, the expense is never sent and shows under Only you, a shared expense before the other person joins keeps its participants, a later one splits between both, totals count each once, Balances; New trip, Trip expense on the trip, Delete refused while an entry is assigned and allowed once it is moved ([native trips](trips.md)) | Full |
| `AddEntryOverSettingsTests` | iPad: Add entry from Settings › Currency opens over the Settings column and leaves the page in place (MAZ-78) | Full |
| `ReceiptJourneyTests` | Photo and PDF upload, preview and share with SHA-256 round trips and another account's 404; upload failure and Try again; oversized and renamed files refused; pickers cancelled at XL text; session ended during upload with the draft back; the viewer's 404, offline and Try again ([native receipts](receipts.md#tests)) | Full |
| `ScreenshotTests` | Home, Activity, Settings in light/dark × default/XL text/Reduce Transparency/Reduce Motion; sign-in, keyboard and error in light/dark | Screenshots |
| `EntryJourneyTests` | Add expense and income, kind filter keeps totals, edit the amount from the detail, delete (dialog dismissed, then confirmed), relaunch; HTTP 500 during sync keeps the entry and syncs it once. Server totals checked after each write (MAZ-82) | Full |
| `SearchJourneyTests` | Online keyword and typo search through the .NET/PostgreSQL search endpoint and the empty state; device search with a pending change, then the server again after reconnect (MAZ-82) | Full |
| `OrganizeJourneyTests` | Create an account; create, use and rename a category; a monthly schedule records its first date and, relaunched a month later, the next one (MAZ-82) | Full |
| `SyncConflictTests` | Two devices edit one entry while this one is offline: both fields survive, plus the other device's new entry; delete here versus edit there keeps the delete (MAZ-82) | Full |
| `SettingsJourneyTests` | Light, Dark and System kept across relaunch; the app lock explains and stays off without Face ID or a passcode (MAZ-82) | Full |
| `ReduceTransparencyTests` | Penny's Reduce transparency (MAZ-250): with it on, the bars of a Settings page, the Settings sheet, a page pushed on Home and the Add entry sheet are the solid surface color (sampled pixels), in light and dark, and the choice survives a relaunch | Full |
| `AppLockDelayTests` | Lock after: Immediately locks on return and keeps the Add entry draft; After 1 minute stays open on a quick return and locks after the (shortened) minute; After 5 minutes stays open past one minute; a cold launch always locks and keeps the choice (MAZ-133). Uses the Face ID stand-in and a 15-second minute; a quick trip that takes longer than the minute fails as a slow runner, not as a lock bug | Full |
| `AccessibilityAuditTests` | Accessibility audits of the main screens in five variants and of sign-in; VoiceOver labels; keyboard-safe Add entry at AX-XXXL (MAZ-82) | Screenshots |
| `PerformanceTests` | Launch, first sync, Activity, scroll and search baselines (MAZ-82) | Performance |

The [native QA matrix](qa.md) traces every parity area and redesign card to these suites and lists device-only checks, budgets and gaps. The per-card comparison (MAZ-122) builds on this harness: the **Cards** plan (`ios.sh ui-test cards`) seeds each card's state from `contracts/fixtures/redesign-states.json` and captures it as `card-<id>-<appearance>` ([visual acceptance](../design/visual-acceptance.md#captures)).

## Accessibility identifiers

Tests find elements only by identifier, never by visible text (except system-provided dialog buttons and tab bar labels, which have none). The identifiers live in `PennyAccessibility.AccessibilityID` and are mirrored as string literals in the views.

- `<area>.<element>`, lowerCamelCase segments: `auth.email`, `home.settings`, `settings.syncStatus`.
- Each screen's root is `screen.<name>`: `screen.home`, `screen.activity`, `screen.currency` (one per row of MAZ-122's screen-to-test matrix).
- Rows and options end with the model's stable id or raw value: `entry.<transaction id>`, `trip.<id>`, `currency.EUR`, `appearance.dark`, `settings.<SettingsRoute>`, `tab.<AppTab>`, `sidebar.<item>`. Never an index or a title.
- iPhone and iPad keep their own areas for navigation (`tab.*` and `sidebar.*`); screens are shared.

`AccessibilityIDTests` (PennyKit, runs in `ios.sh package-test`) fails when an identifier breaks the convention, is duplicated, or is listed in `AccessibilityID` but not set by any view. A new screen adds its literal in the view and its constant in `AccessibilityID` in the same change.

## Flaky-test policy

- The Smoke plan has no retries: a smoke failure blocks the PR. If a smoke test fails without a product cause, fix it or move it out of Smoke the same day with a linked issue; never add sleeps.
- The Full plan retries a failed test once. A test that passes only on retry is flaky: open an issue with the xcresult, and fix or quarantine it (`throw XCTSkip("Flaky: MAZ-…")`) within a week.
- Keep element lookups cheap (MAZ-163). `Penny.element(_:)` looks an identifier up among elements of its type (`Penny.elementType(of:)`); an identifier that is not in that table falls back to a query over every element, which reads the identifier of everything on screen, one accessibility round trip each. On a slow runner a large iPad screen made that time out ("Timed out while evaluating UI query"), while the app itself was idle. The table covers every identifier the Smoke and Full plans find (MAZ-196), except the few whose type differs between devices or states (`entryForm.amount` is a keypad display or a field, `banner.sync` a label or a button) or that only one device shows. Add an identifier to the table only after reading its type on both devices, in an "App UI hierarchy" attachment or with a temporary probe that logs `element.elementType` from `wait(for:)` as an activity (`XCTContext.runActivity`; an attachment added in `tearDown` is dropped): with the wrong type, `wait(for:)` times out and `waitForAbsence(of:)` passes at once. Reuse a resolved `XCUIElement` instead of building the query again, as `tap(_:)` and `popSettingsPages` do.
- Wait on conditions, never on time: `Penny.wait(for:)`, `waitForSelection`, `waitForEntry` (pulls to refresh) and `Stack.waitForLedger` (polls the server).
- Failures stop the test: helpers throw `UIExpectationFailed` rather than `XCTFail`, because XCTest cannot stop async test code after a soft failure. Do not snapshot the app from `record(_:)`: it deadlocks async UI tests.

## Findings and known issues

- **Fixed**: `AdaptiveColor.color` (PennyDesign) trapped when SwiftUI resolved a color on its async render thread (main-actor closure under the module's default isolation); it crashed sign-in, account creation and offline journeys. The getter is now `nonisolated`.
- **Mitigated, not confirmed**: on iPad, going back from Settings › Currency in the detail column crashed once in SwiftUI (`NavigationColumnState.boundPathChange`, `swift_unexpectedError`) in `test_whenChangesArePending_SignOut…`; it did not reproduce in isolation. The Settings stack in the split view's detail column (`SplitShell`) was the only one without its own identity, so the column could carry another stack's state (a `[DetailRoute]` path) into its `[SettingsRoute]` path; it now has one, like the tab and Manage stacks (MAZ-141). Watch the `full` plan on iPad for a recurrence.
- **Fixed** (MAZ-78): on iPad, Add entry opened from a page pushed in Settings closed Settings (`ShellRoute.openAddEntry`), so the split view swapped its detail column from the bound Settings stack to Home in the same update as the sheet appeared, and SwiftUI crashed (`NavigationColumnState.boundPathChange`, `swift_unexpectedError`). Settings is the detail column on iPad, not a sheet, so Add entry now opens over it (`ShellRoute.settingsIsColumn`, set from the size class). `Penny.popSettingsPages()` taps the navigation bar's `BackButton` instead of its first button, which on iPad was the sidebar's Add entry; that is how `AuthJourneyTests`' sign-out journey hit the crash.
- **Fixed**: at the largest accessibility text size the demo banner on iPhone wrapped its title mid-word ("Change-s"). At accessibility sizes `StatusBanner` puts its action under the text, so the title has the full width and wraps between words (MAZ-141); check the `large-text` screenshots.

- **Fixed** (MAZ-82): on iPad, Settings › Recurring, Accounts or Categories crashed the app every time (`OrganizeJourneyTests`, three of three). The row pushed the page onto the bound Settings path, which also flipped `ShellRoute.sidebarSelection` from Settings to that Manage page, so the detail column swapped stacks in the same update while the outgoing Settings stack saw its bound path change: the same `NavigationColumnState.boundPathChange` class of crash as above (confirmed from the crash report). `SplitShell` now binds the Settings column to the path without Manage pages (which have their own stack), and on iPad those rows select the sidebar's Manage item instead of pushing; iPhone keeps the push. A selection-only change still crashed until the binding was filtered.
- **Fixed** (MAZ-82): `PENNY_TEST_TODAY` pinned the screens' day but not the offline store's, which kept recording due recurrence with the real date. A test that relaunched on a later pinned day never saw the next occurrence (and a run on a real date past the pinned one could record occurrences early). `RootView` now hands `AppServices.today` to `OfflineLedgerStore.standard(today:)`; production still uses the device's day.
- **Driver note** (MAZ-82): on iOS 27 a confirmation dialog opened from a toolbar button on iPhone is a popover with no Cancel button, so `deleteEntry.cancel` never appears; `Penny.cancelDialog` dismisses through the system's `PopoverDismissRegion` instead.

- **Fixed** (MAZ-163): the required Smoke plan failed now and then on GitHub-hosted runners with "Timed out while evaluating UI query" (iPad sign-in, iPhone Add expense), while it always passed locally. A spindump showed XCTest waiting on accessibility IPC, one round trip per element, for `Penny.element(_:)`'s query over every element (`descendants(matching: .any)`). Lookups are now typed, which halved their time on the iPad simulator locally (sign-in 0.52 s → 0.26 s, the tab bar's Add 0.71 s → 0.38 s per lookup), and `tap(_:)` no longer resolves its element twice. Limits: identifiers outside `Penny.elementType(of:)` still use the slow query (MAZ-196 extended the table to the Full plan), and a query still walks the screen's tree, so an iPad screen with a long list stays the slowest case; tests run 2–4 times slower on the runner than locally, which the timings in the job summary track.
- **Fixed** (MAZ-212): card captures that sign in (`iphone-sign-in`, `iphone-add-income`) now and then hit the 5-minute limit, and the smoke journeys' sign-in timed out waiting for Home. With the keyboard up on the email or password field, which shows the system's Passwords AutoFill bar, every XCTest action logged "App animations complete notification not received" after waiting 60 s for the app to idle, while the spindump showed Penny's main thread asleep. `prepare_ui_device` now turns password AutoFill off on each simulator (`allowPasswordAutoFill` in its configuration-profile settings), and `Penny.type` taps a field again when the first tap didn't give it keyboard focus (the "Neither element nor any descendant has keyboard focus" failure on `auth.email`). `Stack` requests wait 60 s instead of 30 and retry a read that timed out (NSURLErrorDomain -1001 against a just-started API on a runner). A run that still hangs is stopped by the watchdog (see Hangs above).

- **Mitigated, not confirmed** (MAZ-196): the Smoke plan's relaunch journey on iPad hit its 5-minute limit on a GitHub-hosted runner (the retry then ran 0 tests, the timed-out test being the last), while it passed locally. Right after the relaunch, `sidebar.activity` (already a typed query) took 30 s per existence check and failed with "Failed to get match". XCTest's spindump showed Penny's main thread evaluating the query in-process, blocked in `writev` on disk for each element attribute, with the app otherwise idle and only about 100 elements on screen, while XCTest recorded the large iPad screen as video (17 MB) on a 3-CPU runner. The plans now set `preferredScreenCaptureFormat` to `screenshots`, so failures keep step screenshots instead of a recording. Watch the iPad Smoke timings; if it recurs, the cause is elsewhere.
- **Mitigated, not confirmed** (MAZ-195): the Smoke plan's sign-in on iPad hit its 5-minute limit on GitHub-hosted runners (pull requests and integration branches, at random). Right after the password was typed, the app's accessibility snapshot stopped answering for about two and a half minutes, so the check of the typed bullets (`field.elementType`, `field.value`) timed out three times. `Penny.signIn` now ends the password with Return, which submits the form without querying the app while the secure field's keyboard is up, and falls back to the checked typing and Sign in only if the shell doesn't come. It passes locally on both devices; watch the iPad Smoke runs.
- **Fixed** (MAZ-195): Full journeys that failed every run on master were out of date with the screens, not app bugs. The wide iPad household and shared trip (`ipad-shared`, `ipad-trip`) have no section segments and select an expense beside the list (its page opens from Edit, history and receipt); on iPhone, Invite is in the … menu on People; a repaid share is a green Paid beside the name, not in its label; at the largest text the iPhone keypad covers the form's lower rows, so `Penny.revealAboveKeypad` scrolls them up first; on iPad, a tap on an Activity row while another entry's detail was showing was dropped, and Delete then removed that other entry, so `openEntry` waits for the row to be selected; and a dropped tap on the Activity search field is retried until it has keyboard focus.

## Debugging

1. Open `test-results/ios/ui/<plan>/<device>.xcresult` in Xcode: the failing step, its UI snapshot and the "App UI hierarchy" attachment (search it for the identifier that was not found).
2. Check `server/api.log` for the requests around the failure (status codes, faults applied).
3. Re-run one test: `PENNY_DEVICES=iphone PENNY_UI_ONLY=PennyUITests/<Class>/<test> apps/ios/scripts/ios.sh ui-test full`.
4. Or keep an environment up (`node scripts/test-env/penny-env.mjs up --oidc`) and run the test from Xcode with breakpoints; `node scripts/test-env/penny-env.mjs status` shows the clock and active faults.

## CI

`ios.yml` job `ui-smoke` (every PR touching the app, the contracts, the backend or the test environment, except Renovate's backend updates and Release Please's branch; [testing](../development/testing.md)) and `ios-ui-matrix.yml` (nightly at 07:17 UTC, on published releases, and on demand with a choice of plans) run on the `xcode-27` runner and upload `test-results/ios/ui/`; each job summary shows the plan's timings table. GitHub-hosted Apple Silicon macOS runners cannot run Linux containers, so both jobs install Nix, build `.#test-postgres` (PostgreSQL 18 with pgvector, locked by `flake.lock`) and run the stack with `PENNY_POSTGRES=native` ([without a container runtime](../reference/test-environment.md#without-a-container-runtime)). Locally, `ios.sh ui-test` uses Docker or Podman as before, or the same native mode when those two variables are set.

## Privacy

Accounts, emails and entries are synthetic (`.test` domains, generated passwords). The control token reaches the runner only through the environment and is never attached or logged; server artifacts exclude tokens and passwords (MAZ-62). Screenshots show only the synthetic data.
