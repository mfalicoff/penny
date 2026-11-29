# Native iOS app

This is the SwiftUI iPhone/iPad app (MAZ-66 onward). It is Penny's only iOS app; don't add React Native or other cross-platform app code. Read [README.md](README.md) for layout, commands, environments and signing.

## Rules

- Xcode is pinned in `.xcode-version` (27.2); the minimum OS is iOS 26.0, iPhone and iPad only. Don't raise or lower either without updating README.md, the xcconfigs, `PennyKit/Package.swift` and `BuiltAppTests`.
- Use `apps/ios/scripts/ios.sh` for every build, test and lint. It removes the Nix shell's SDK/compiler variables; bare `xcrun`/`xcodebuild` in the direnv shell use the wrong SDK.
- Every `ios.sh` command that uses a simulator (`test`, `launch`, `ui-test`, `ci`) creates its own iPhone and iPad (or only the one `PENNY_DEVICES` names) named `penny-run <type> <pid> <checkout>` and deletes them when it ends, so two sessions can test on one Mac at once, each in its own checkout (DerivedData, results and the test API are per checkout and per run too). Each run also deletes the simulators a killed run left behind (their process is gone) and pre-MAZ-212 `penny-ci` ones that have been idle for two hours. Never test on a shared, named simulator (`booted`, "iPhone 18 Pro") and never delete another run's `penny-run` devices by hand.
- Keep build settings in `Configuration/*.xcconfig`, not in `project.pbxproj`. The project uses synchronized folders: add files under `Penny/`, `PennyTests/`, `PennyWidgets/` or a PennyKit module, never by editing the project file.
- Put features in PennyKit modules; keep the app target thin. Dependencies point one way: PennyUI → PennyDesign, PennyUI → PennyData → PennyDomain; PennyWidgetUI → PennyDesign, PennyData (never PennyUI). PennyDomain and PennyData must not import SwiftUI/UIKit/AppKit. Add a module as a new PennyKit target with its own test target; the PennyKit-Package scheme picks it up automatically.
- Never change the bundle id, App Group, URL scheme, widget extension id or widget kinds (`PennyDomain.AppIdentity`); they are frozen for TestFlight/App Store continuity, even where a name looks outdated. New entitlements need the Apple App ID and profiles updated first (`docs/ios/ipa.md`).
- Anything for tests only goes behind `#if PENNY_TEST_CONTROLS` (Debug only). `ios.sh release-check` fails if it reaches Release.
- Follow `contracts/design-baseline.json`: light and dark only, SF Pro text styles (Dynamic Type) and SF Symbols, no bundled fonts. Use `PennyColor` semantic colors; copper is the only tint and expenses use the label color, never red. Liquid Glass (`.glassEffect`, `pennyGlass`) only on the control layer, with an opaque surface under Reduce Transparency; money and lists stay solid. When a token changes, change the baseline and `Tokens.swift` together.
- Match OpenAPI and the fixtures through `PennyContracts`. Preserve durable pending base/local snapshots (MAZ-71).
- Give every new screen a `screen.<name>` root and `<area>.<element>` identifiers (model ids, never indexes or titles, for rows), add each to `PennyAccessibility.AccessibilityID` in the same change, and keep UI tests (`PennyUITests`, XCTest with `test_when…` names) on identifiers and the real API, never mocks ([native UI tests](../../docs/ios/ui-tests.md)).
- Use Swift Testing and name tests `whenCondition_Subject_ShouldOutcome`. Cover failure paths. Use fixture data, `.test` domains and loopback servers only; no personal financial data or credentials.
- No third-party Swift packages without a pinned exact version, a committed `Package.resolved` and a reason in README.md.

## Before you finish

Run `apps/ios/scripts/ios.sh format`, then `apps/ios/scripts/ios.sh ci` (lint, host package tests, clean iPhone and iPad simulator tests, Release check), plus `node scripts/check-version.mjs` when the version changes. APNs, widgets and TestFlight upgrades also need physical-device evidence.
