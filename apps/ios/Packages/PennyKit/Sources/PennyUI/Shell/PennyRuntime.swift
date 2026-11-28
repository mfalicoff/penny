import Foundation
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
        shortcuts = ShortcutsStore(files: ledgers.files, now: services.now)
    }

    /// The App Intents' work, acting for whoever is signed in now.
    public var actions: ShortcutActions {
        ShortcutActions(
            account: { [weak self] in await self?.currentAccount() ?? .signedOut }, ledgers: ledgers,
            shortcuts: shortcuts,
            saved: { [weak self] scope in await self?.didSaveFromShortcut(scope) })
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
