import Foundation
public import Observation
public import PennyDomain

/// What the purchase screens say when the server didn't do what was asked.
public enum PurchaseInboxFailure {
    public static let offline =
        "Connect to the internet to review purchases. Purchases you pay for meanwhile wait on this iPhone."

    public static func message(_ error: any Error) -> String {
        guard let error = error as? APIError else { return "Something went wrong. Try again." }
        switch error.code {
        case .purchaseInboxAlreadyDone?: return "This purchase was already handled on another device."
        case .purchaseInboxFull?: return "Your Inbox holds 1,000 purchases. Review some before more can sync."
        case .purchaseInboxNotFound?: return "This purchase isn't in your Inbox anymore."
        case .purchaseInboxInvalidCards?: return "Each card needs a name of up to 50 characters, used once."
        default: break
        }
        switch error {
        case .offline, .timeout, .unreachable: return "Penny can't reach the server. Try again when you're online."
        case .notFound: return "This purchase isn't in your Inbox anymore."
        case .forbidden(let message, _), .badRequest(let message, _), .conflict(let message, _):
            return message ?? "The server refused this change. Try again."
        case .unauthorized: return "Your session ended. Sign in again."
        default: return "Penny couldn't reach your Inbox. Try again."
        }
    }
}

/// The purchases in the Inbox for one signed-in account (MAZ-291): the ones still on this device
/// ("Not synced yet"), the server's To review and Done, triage, Undo, and the card mapping of
/// Settings › Shortcuts. Reading and triage need a connection; captures never do.
@MainActor
@Observable
public final class PurchaseInboxModel {
    public enum Load: Equatable, Sendable {
        case idle, loading, loaded
        case failed(String)
    }

    public private(set) var items: [PurchaseInboxFilter: [WirePurchaseInboxItem]] = [:]
    public private(set) var loads: [PurchaseInboxFilter: Load] = [:]
    /// Captures on this device, not uploaded yet, newest first.
    public private(set) var local: [CapturedPurchase] = []
    /// The card mapping (the server's, or as last kept on this device).
    public private(set) var cards: [WireCardAccount] = []
    public private(set) var cardsLoaded = false
    /// Settings › Shortcuts › Default category.
    public private(set) var defaultCategoryId: String?
    /// The server answered 404: it predates captured purchases (contract 2.5.0).
    public private(set) var isUnsupported = false
    /// The Inbox is full on the server: captures wait on this device.
    public private(set) var isFull = false
    public private(set) var isWorking = false
    /// The newest capture that saved nothing since the last one Penny kept, for Settings › Shortcuts:
    /// the Apple Pay automation says nothing while paying.
    public private(set) var captureProblem: CaptureProblem?
    @ObservationIgnored private var cursors: [PurchaseInboxFilter: String] = [:]
    @ObservationIgnored private var watching: Task<Void, Never>?

    @ObservationIgnored private let service: (any PurchaseInboxService)?
    @ObservationIgnored private let store: ShortcutsStore?
    @ObservationIgnored private let scope: AccountScope?
    @ObservationIgnored private let available: @MainActor () -> Bool

    /// - Parameters:
    ///   - service: nil in the demo and previews.
    ///   - store: this device's captures and Shortcuts settings; nil in the demo and previews.
    ///   - available: whether online-only actions can run now.
    public init(
        service: (any PurchaseInboxService)?, store: ShortcutsStore? = nil, scope: AccountScope? = nil,
        available: @escaping @MainActor () -> Bool = { true }
    ) {
        self.service = service
        self.store = store
        self.scope = scope
        self.available = available
    }

    isolated deinit { watching?.cancel() }

    public var isSupported: Bool { service != nil && !isUnsupported }
    public var isAvailable: Bool { service != nil && available() }

    /// To review, newest first: the server's, and this device's captures not uploaded yet. A capture
    /// that reports a purchase already listed from another source shows in that purchase, as the
    /// server will merge it (MAZ-297), so the same purchase is never listed twice.
    public var toReview: [WirePurchaseInboxItem] {
        let server = items[.toReview] ?? []
        let uploaded = Set(server.flatMap { PurchaseSources.sources(of: $0).map(\.idempotencyKey) })
        let ids = Set(server.map(\.id))
        let mine = local.filter { !uploaded.contains($0.idempotencyKey) }.map(\.item).filter { !ids.contains($0.id) }
        return PurchaseSources.combined(server: server, local: mine)
    }

    /// Skipped notifications, the text of captured ones and each source's last capture, on this
    /// device only (MAZ-297).
    public var notifications: NotificationCaptureLog { store?.notifications ?? .none }

    /// The purchase's reports still waiting on this device.
    public func localSources(_ item: WirePurchaseInboxItem) -> [WirePurchaseSource] {
        let keys = Set(local.map(\.idempotencyKey))
        return PurchaseSources.sources(of: item).filter { keys.contains($0.idempotencyKey) }
    }

    public var done: [WirePurchaseInboxItem] { items[.done] ?? [] }

    public func list(_ filter: PurchaseInboxFilter) -> [WirePurchaseInboxItem] {
        filter == .toReview ? toReview : done
    }

    public func load(_ filter: PurchaseInboxFilter) -> Load { loads[filter] ?? .idle }
    public func hasMore(_ filter: PurchaseInboxFilter) -> Bool { cursors[filter] != nil }

    /// Purchases to review, counted for the badge and the nudge.
    public var toReviewCount: Int { toReview.count }
    public var hasMoreToReview: Bool { cursors[.toReview] != nil }

    public func isLocal(_ item: WirePurchaseInboxItem) -> Bool { item.id.hasPrefix(CapturedPurchase.localPrefix) }

    public func item(id: String) -> WirePurchaseInboxItem? {
        toReview.first { $0.id == id } ?? done.first { $0.id == id }
    }

    /// The card names purchases used that have no mapping yet ("Seen in a purchase").
    public var unmappedCards: [String] { unmappedCards(ledger: nil) }

    /// The same, leaving out cards named like one of the ledger's accounts, which use it (MAZ-297).
    public func unmappedCards(ledger: Ledger?) -> [String] {
        let mapped = Set(
            cards.map { PurchaseInboxRules.normalized($0.card) }
                + (ledger?.accounts ?? []).map { PurchaseInboxRules.normalized($0.name) })
        var seen = Set<String>()
        var names: [String] = []
        for item in toReview + done {
            guard let card = item.card, !card.isEmpty else { continue }
            let key = PurchaseInboxRules.normalized(card)
            if !mapped.contains(key), seen.insert(key).inserted { names.append(card) }
        }
        return names
    }

    // MARK: Reading

    /// Follows captures added by the Shortcuts actions while Penny runs. Call once.
    public func start() {
        guard watching == nil, let store, let scope else { return }
        watching = Task { [weak self] in
            await self?.reloadLocal()
            for await changed in await store.changes() where changed == scope {
                guard let self else { return }
                let before = Set(self.local.map(\.idempotencyKey))
                await self.reloadLocal()
                // Captures uploaded elsewhere (the runtime, after a tap) are on the server now.
                if !before.subtracting(self.local.map(\.idempotencyKey)).isEmpty { await self.refresh(.toReview) }
            }
        }
    }

    /// Reads this device's captures and Shortcuts settings again.
    public func reloadLocal() async {
        guard let store, let scope else { return }
        let record = try? await store.record(for: scope)
        local = (record?.queue ?? []).sorted { $0.capturedAt > $1.capturedAt }
        defaultCategoryId = record?.defaultCategoryId
        if !cardsLoaded, let kept = record?.cards { cards = kept }
        captureProblem = store.problems.unresolved.first
    }

    /// Uploads this device's captures, then reads To review again.
    public func refresh() async {
        await upload()
        await refresh(.toReview)
    }

    /// Sends this device's captures. Nothing is lost when it can't: they wait for the next sync.
    public func upload() async {
        guard let service, let store, let scope, available(), !isUnsupported else { return }
        guard !(await store.queued(for: scope)).isEmpty else { return }
        let result = await store.upload(for: scope, using: service)
        isFull = result.inboxFull
        await reloadLocal()
        if !result.uploaded.isEmpty {
            var list = items[.toReview] ?? []
            // A capture that merged into a listed purchase answers with that purchase, now with
            // one more source (MAZ-297).
            for item in result.uploaded where !item.isDone {
                list.removeAll { $0.id == item.id }
                list.append(item)
            }
            items[.toReview] = list.sorted { $0.capturedAt > $1.capturedAt }
        }
    }

    public func refresh(_ filter: PurchaseInboxFilter) async {
        guard let service, available() else { return }
        if items[filter] == nil { loads[filter] = .loading }
        do {
            let page = try await service.purchases(filter, before: nil)
            items[filter] = page.items
            cursors[filter] = page.next
            loads[filter] = .loaded
            isUnsupported = false
        } catch is CancellationError {
            if loads[filter] == .loading { loads[filter] = .idle }
        } catch let error as APIError where error.code == nil && error.status == 404 {
            // A server before contract 2.5.0: no purchases in its Inbox.
            isUnsupported = true
            items[filter] = []
            cursors[filter] = nil
            loads[filter] = .loaded
        } catch {
            loads[filter] = .failed(PurchaseInboxFailure.message(error))
        }
    }

    public func loadMore(_ filter: PurchaseInboxFilter) async {
        guard let service, available(), let cursor = cursors[filter] else { return }
        do {
            let page = try await service.purchases(filter, before: cursor)
            let known = Set((items[filter] ?? []).map(\.id))
            items[filter, default: []].append(contentsOf: page.items.filter { !known.contains($0.id) })
            cursors[filter] = page.next
        } catch {
            loads[filter] = .failed(PurchaseInboxFailure.message(error))
        }
    }

    // MARK: Triage

    /// Records how the purchase left To review (after its entry was saved). A purchase still on
    /// this device is uploaded first. Returns the failure's message.
    public func resolve(_ item: WirePurchaseInboxItem, _ resolution: WirePurchaseResolution) async -> String? {
        await run { service in
            let id = try await self.serverID(item, service)
            let resolved = try await service.resolve(id: id, resolution)
            self.moveToDone(resolved, replacing: item.id)
        }
    }

    /// Undo of a discard (or an add whose entry was undone): back to To review.
    public func reopen(_ item: WirePurchaseInboxItem) async -> String? {
        await run { service in
            let reopened = try await service.reopen(id: item.id)
            self.items[.done]?.removeAll { $0.id == item.id }
            var list = (self.items[.toReview] ?? []).filter { $0.id != item.id }
            list.append(reopened)
            self.items[.toReview] = list.sorted { $0.capturedAt > $1.capturedAt }
        }
    }

    /// Split into two (MAZ-297): the merged purchase becomes one per source, which never merge
    /// again. Its reports still on this device upload first. Returns the failure's message.
    public func split(_ item: WirePurchaseInboxItem) async -> String? {
        await run { service in
            let id = try await self.serverID(item, service)
            let parts = try await service.split(id: id)
            let ids = Set(parts.map(\.id) + [item.id])
            var list = (self.items[.toReview] ?? []).filter { !ids.contains($0.id) }
            list.append(contentsOf: parts.filter { !$0.isDone })
            self.items[.toReview] = list.sorted { $0.capturedAt > $1.capturedAt }
        }
    }

    private func serverID(_ item: WirePurchaseInboxItem, _ service: any PurchaseInboxService) async throws -> String {
        guard isLocal(item) else {
            // A report of it still on this device uploads first, so it merges into this purchase
            // rather than coming back as its own once this one is done.
            if !localSources(item).isEmpty, let store, let scope {
                _ = await store.upload(for: scope, using: service)
                await reloadLocal()
            }
            return item.id
        }
        let key = String(item.id.dropFirst(CapturedPurchase.localPrefix.count))
        guard let purchase = local.first(where: { $0.idempotencyKey == key }) else {
            throw APIError.notFound(message: nil)
        }
        let uploaded = try await service.capture(purchase.upload)
        if let store, let scope {
            _ = await store.upload(for: scope, using: service)
        }
        local.removeAll { $0.idempotencyKey == key }
        return uploaded.id
    }

    private func moveToDone(_ resolved: WirePurchaseInboxItem, replacing id: String) {
        items[.toReview]?.removeAll { $0.id == id || $0.id == resolved.id }
        var done = (items[.done] ?? []).filter { $0.id != resolved.id }
        done.insert(resolved, at: 0)
        items[.done] = done
    }

    // MARK: Card mapping and default category

    public func refreshCards() async {
        guard let service, available() else { return }
        do {
            cards = try await service.cards().cards
            cardsLoaded = true
            if let store, let scope { await store.keepCards(cards, for: scope) }
        } catch {
            // Keep the mapping as last kept; the page says to connect when saving.
        }
    }

    /// Adds, renames or reassigns a card (`original` is the name it had, nil for a new one), or
    /// removes it (`accountId` nil). Returns the failure's message.
    public func saveCard(original: String?, name: String, accountId: String?) async -> String? {
        let trimmed = PurchaseCaptureRules.card(name) ?? ""
        var next = cards
        if let original {
            next.removeAll { PurchaseInboxRules.normalized($0.card) == PurchaseInboxRules.normalized(original) }
        }
        if let accountId {
            guard !trimmed.isEmpty else { return "Enter the card's name as Wallet shows it." }
            guard
                !next.contains(where: {
                    PurchaseInboxRules.normalized($0.card) == PurchaseInboxRules.normalized(trimmed)
                })
            else { return "You already have a card with this name." }
            guard next.count < APIClient.maxCards else { return "You can map up to 50 cards." }
            next.append(WireCardAccount(card: trimmed, accountId: accountId))
        }
        return await run { service in
            self.cards = try await service.replaceCards(next).cards
            self.cardsLoaded = true
            if let store = self.store, let scope = self.scope { await store.keepCards(self.cards, for: scope) }
        }
    }

    public func setDefaultCategory(_ id: String?) async {
        guard let store, let scope else {
            defaultCategoryId = id
            return
        }
        try? await store.setDefaultCategory(id, for: scope)
        defaultCategoryId = id
    }

    private func run(_ action: @MainActor (any PurchaseInboxService) async throws -> Void) async -> String? {
        guard let service else { return "Sign in to review purchases." }
        guard available() else { return PurchaseInboxFailure.offline }
        isWorking = true
        defer { isWorking = false }
        do {
            try await action(service)
            return nil
        } catch is CancellationError {
            return nil
        } catch {
            return PurchaseInboxFailure.message(error)
        }
    }
}
