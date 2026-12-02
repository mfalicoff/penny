public import Foundation
import OSLog
public import PennyData
import PennyDomain
import SwiftUI

extension EnvironmentValues {
    /// The process's runtime, for the shell's Shortcuts settings and the Inbox's captures (MAZ-291).
    @Entry var pennyRuntime: PennyRuntime?
}

/// What one app process has once, shared by the screens and the App Intents (MAZ-291): the
/// offline ledger store, the sign-in, the sync model and the Shortcuts store. The intents run in
/// the app's process (never an extension), so a capture or a Siri expense saves through the same
/// engine as the screens and never races them. `PennyApp` creates it before any scene, because
/// an intent may launch Penny in the background with no window at all.
@MainActor
public final class PennyRuntime {
    public let ledgers: OfflineLedgerStore
    public let auth: AuthController
    public let sync: LedgerSyncModel
    public let shortcuts: ShortcutsStore
    /// Penny is showing the temporary demo: the actions refuse (`ShortcutRefusal.demo`).
    public internal(set) var isShowingDemo = false
    private let telemetry: TelemetryRecorder
    let now: @Sendable () -> Date
    /// Ask Penny's model for the "Ask Penny" intent (MAZ-298), from `AppServices.ask`.
    let askEngine: AskEngine
    nonisolated private static let log = Logger(subsystem: "com.mfalicoff.penny", category: "shortcuts")

    public init(
        configuration: AppConfiguration, services: AppServices, notifications: PushNotifications? = nil,
        auth: AuthController? = nil
    ) {
        // The store records due recurrence with the same day the screens use (a pinned day in UI tests).
        let ledgers = OfflineLedgerStore.standard(today: services.today)
        self.ledgers = ledgers
        let auth =
            auth
            ?? AuthController(
                defaultServer: configuration.defaultServerURL,
                // MAZ-129: spans, `traceparent` and server errors, only for what the person shares.
                transport: TracingTransport(recorder: services.telemetry.recorder), localData: ledgers,
                devices: notifications?.devices ?? NoDeviceRegistration())
        self.auth = auth
        sync = LedgerSyncModel(auth: auth, store: ledgers)
        shortcuts = ShortcutsStore(
            files: ledgers.files, now: services.now, problems: CaptureProblemLog(),
            notifications: NotificationCaptureLog())
        telemetry = services.telemetry.recorder
        now = services.now
        askEngine = services.ask
    }

    /// The App Intents' work, acting for whoever is signed in now.
    public var actions: ShortcutActions {
        ShortcutActions(
            account: { [weak self] in await self?.currentAccount() ?? .signedOut }, ledgers: ledgers,
            shortcuts: shortcuts,
            saved: { [weak self] scope in await self?.didSaveFromShortcut(scope) },
            reported: { [shortcuts, telemetry, now] report in
                Self.report(report, problems: shortcuts.problems, telemetry: telemetry, at: now())
            })
    }

    /// Capture purchase as the intent runs it (and the UI tests' hook): the automation's text,
    /// with the iPhone's region currency for a bare "$" when the ledger's isn't on this device yet,
    /// and the Currency parameter's value when Shortcuts filled it.
    public func capturePurchase(
        merchant: String?, amount: String?, amountValue: Decimal? = nil, valueCurrency: String? = nil,
        card: String?, at date: Date? = nil
    ) async throws(ShortcutRefusal) {
        try await actions.capture(
            merchant: merchant, amountText: amount, amountValue: amountValue, valueCurrency: valueCurrency,
            card: card, regionCurrency: Locale.current.currency?.identifier, at: date)
    }

    /// Capture from notification as the intent runs it (and the UI tests' hook, MAZ-297): the
    /// notification's Title, Subtitle and Body and the app it came from.
    @discardableResult
    public func captureNotification(
        title: String?, subtitle: String?, body: String?, source: NotificationSource, app: String?, at date: Date? = nil
    ) async throws(ShortcutRefusal) -> ShortcutActions.NotificationOutcome {
        try await actions.captureNotification(
            title: title, subtitle: subtitle, body: body, source: source, app: app,
            regionCurrency: Locale.current.currency?.identifier, at: date)
    }

    /// Capture purchase says nothing while paying, so what it did goes to the unified log, to
    /// Settings › Shortcuts when it saved nothing, and, when the person shares errors, to telemetry
    /// (the refusal's code only: never the merchant, amount or card).
    nonisolated static func report(
        _ report: CaptureReport, problems: CaptureProblemLog, telemetry: TelemetryRecorder, at date: Date
    ) {
        problems.record(report, at: date)
        switch report {
        case .saved:
            log.info("Capture purchase kept a purchase for the Inbox")
        case .refused(let refusal, _):
            // Only the code: what the automation gave for the amount stays in Settings › Shortcuts.
            log.error("Capture purchase saved nothing: \(refusal.code, privacy: .public)")
            telemetry.record(
                TelemetryLog(
                    time: date, severity: .warn, body: "Capture purchase saved nothing",
                    attributes: ["exception.type": "shortcuts.capture_refused", "penny.refusal": refusal.code]))
        }
    }

    /// The account the actions act for. In a background launch nobody has restored the session
    /// yet: start it, and wait only until the saved session is read (not for the server to
    /// confirm it, which needs the network).
    func currentAccount() async -> ShortcutAccount {
        if isShowingDemo { return .demo }
        if auth.state == .restoring {
            Task { await auth.restore() }
            let deadline = ContinuousClock.now + .seconds(10)
            while auth.state == .restoring, ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }
        switch auth.state {
        case .signedIn(let account): return .signedIn(account.scope)
        case .signingOut: return .busy
        case .keychainUnavailable: return .locked
        case .restoring, .signedOut, .signingIn: return .signedOut
        }
    }

    /// After a capture or a Siri expense: the sync model follows the account (it may not have
    /// started in a background launch) and syncs when it can; captures upload with the Inbox.
    func didSaveFromShortcut(_ scope: AccountScope) {
        sync.start()
        sync.changedElsewhere()
        uploadCaptures(scope)
    }

    /// Sends the captures waiting on this device, best effort: what can't go now waits for the
    /// Inbox's next refresh. Never in the demo, and only for the account signed in now.
    func uploadCaptures(_ scope: AccountScope) {
        guard let client = auth.client, client.scope == scope, let account = auth.state.account else { return }
        let service = APIPurchaseInboxService(client: client) { [weak self] in
            self?.auth.sessionDidExpire(for: account)
        }
        let shortcuts = self.shortcuts
        Task { _ = await shortcuts.upload(for: scope, using: service) }
    }
}
