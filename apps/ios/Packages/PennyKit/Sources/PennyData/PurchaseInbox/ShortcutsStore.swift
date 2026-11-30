public import Foundation
import PennyDomain

/// A purchase the Apple Pay automation captured on this device and has not uploaded yet
/// (MAZ-291). It becomes `POST /api/purchase-inbox` with the same `idempotencyKey`, so an upload
/// that is retried, or two devices racing, never make a second Inbox item.
public struct CapturedPurchase: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var idempotencyKey: String
    /// Trimmed, at most 100 UTF-16 units.
    public var merchant: String
    /// Minor units of `currency`, above zero.
    public var amount: Int64
    public var currency: String
    /// Trimmed, at most 50 UTF-16 units; nil when Wallet gave none.
    public var card: String?
    /// Unix milliseconds.
    public var capturedAt: Int64
    /// Where it came from (MAZ-297); nil for an Apple Pay tap (and captures kept before 2.9.0).
    public var source: PurchaseSourceKind?
    /// The other app's name, with `source` `other`.
    public var sourceApp: String?

    public var id: String { idempotencyKey }
    public var sourceKind: PurchaseSourceKind { source ?? .applePay }

    public init(
        idempotencyKey: String, merchant: String, amount: Int64, currency: String, card: String?, capturedAt: Int64,
        source: PurchaseSourceKind? = nil, sourceApp: String? = nil
    ) {
        self.idempotencyKey = idempotencyKey
        self.merchant = merchant
        self.amount = amount
        self.currency = currency
        self.card = card
        self.capturedAt = capturedAt
        self.source = source == .applePay ? nil : source
        self.sourceApp = source == .other ? sourceApp : nil
    }

    public var upload: WirePurchaseCapture {
        WirePurchaseCapture(
            idempotencyKey: idempotencyKey, merchant: merchant, amount: amount, currency: currency, card: card,
            capturedAt: capturedAt, source: source, sourceApp: sourceApp)
    }

    /// This report as one source of an Inbox item.
    public var reportSource: WirePurchaseSource {
        WirePurchaseSource(
            idempotencyKey: idempotencyKey, source: sourceKind, sourceApp: sourceApp, merchant: merchant, card: card,
            capturedAt: capturedAt)
    }

    /// As the Inbox lists it before it reaches the server ("Not synced yet").
    public var item: WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: Self.localPrefix + idempotencyKey, merchant: merchant, amount: amount, currency: currency, card: card,
            capturedAt: capturedAt, createdAt: capturedAt, sources: [reportSource])
    }

    /// Ids of purchases still on this device start with this; the server's never do.
    public static let localPrefix = "local:"
}

/// The rules of a capture, shared by the App Intent and its tests.
public enum PurchaseCaptureRules {
    /// The same tap reported twice (the automation can fire twice) within this many
    /// milliseconds is one purchase; also the Siri duplicate window.
    public static let duplicateWindow: Int64 = 120_000

    /// `A-Z a-z 0-9 . _ : -`, 1 to 64 characters (contract 2.5.0).
    public static func isValidKey(_ key: String) -> Bool {
        guard (1...64).contains(key.utf8.count) else { return false }
        return key.utf8.allSatisfy { byte in
            (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
                || byte == 0x2E || byte == 0x5F || byte == 0x3A || byte == 0x2D
        }
    }

    /// A key for a new tap: `ios:` and a UUID (40 characters).
    public static func newKey() -> String { "ios:\(UUID().uuidString)" }

    /// The merchant as uploaded: trimmed, at most 100 UTF-16 units; nil when nothing is left.
    public static func merchant(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : truncated(trimmed, to: APIClient.maxMerchant)
    }

    /// The card as uploaded: trimmed, at most 50 UTF-16 units; nil for none.
    public static func card(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return truncated(trimmed, to: APIClient.maxCardName)
    }

    /// `text` cut to at most `limit` UTF-16 units, on a character boundary, trimmed again.
    public static func truncated(_ text: String, to limit: Int) -> String {
        guard text.utf16.count > limit else { return text }
        var result = ""
        var used = 0
        for character in text {
            let size = character.utf16.count
            guard used + size <= limit else { break }
            result.append(character)
            used += size
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// An amount in `currency`'s minor units, rounded half away from zero; nil for an unknown
    /// currency or an amount out of range.
    public static func minorUnits(_ amount: Decimal, currency: String) -> Int64? {
        guard let units = try? Currencies.minorUnits(currency) else { return nil }
        var scaled = amount * pow(Decimal(10), units)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard rounded.magnitude <= 99_999_999_999 else { return nil }
        return NSDecimalNumber(decimal: rounded).int64Value
    }

    /// Two reports of the same tap or notification: the same source, merchant (ignoring case),
    /// amount, currency and card, captured within `duplicateWindow` of each other. Reports from two
    /// different sources are both kept, and merge in the Inbox instead (`PurchaseSources`).
    public static func isSameTap(_ a: CapturedPurchase, _ b: CapturedPurchase) -> Bool {
        a.reportSource.isSameSource(as: b.reportSource)
            && a.amount == b.amount && a.currency == b.currency
            && a.merchant.lowercased() == b.merchant.lowercased()
            && (a.card ?? "").lowercased() == (b.card ?? "").lowercased()
            && abs(a.capturedAt - b.capturedAt) <= duplicateWindow
    }
}

/// An expense Siri added recently, to skip the same request arriving twice (MAZ-291).
public struct RecentShortcutExpense: Codable, Equatable, Sendable {
    public var entryId: String
    /// `title` lower-cased and trimmed, the amount and the card, joined.
    public var fingerprint: String
    /// Unix milliseconds.
    public var at: Int64

    public init(entryId: String, fingerprint: String, at: Int64) {
        self.entryId = entryId
        self.fingerprint = fingerprint
        self.at = at
    }
}

/// What the Shortcuts actions keep for one account on this device: the captures not uploaded
/// yet, the recent taps and Siri requests (duplicates), and the card mapping and default
/// category as last read, so the actions work offline. It sits next to the account's ledger
/// (`<ledger>.shortcuts`), so removing the account's data removes it too.
public struct ShortcutsRecord: Codable, Equatable, Sendable {
    public static let current = 1
    public var version = current
    /// Captures waiting to upload, oldest first.
    public var queue: [CapturedPurchase] = []
    /// Taps of the last `duplicateWindow`, uploaded or not.
    public var recentTaps: [CapturedPurchase] = []
    public var recentExpenses: [RecentShortcutExpense] = []
    /// The card mapping as last read from or saved to the server.
    public var cards: [WireCardAccount] = []
    /// Settings › Shortcuts › Default category: for a merchant not added before.
    public var defaultCategoryId: String?

    public init() {}
}

/// Why a capture or a Siri request wrote nothing.
public enum ShortcutStorageError: Error, Equatable, Sendable {
    /// Before the first unlock: the file can't be opened yet.
    case unavailable
    case writeFailed
}

extension LedgerFileStore {
    public func shortcutsURL(for scope: AccountScope) -> URL {
        directory.appendingPathComponent("\(fileName(for: scope)).shortcuts")
    }

    /// The record, empty when there is none. An unreadable record reads as empty (it holds
    /// nothing the server doesn't, except captures, which are a convenience).
    public func loadShortcuts(_ scope: AccountScope) throws(ShortcutStorageError) -> ShortcutsRecord {
        let data: Data?
        do {
            data = try fileSystem.read(shortcutsURL(for: scope))
        } catch {
            throw .unavailable
        }
        guard let data, let record = try? JSONDecoder().decode(ShortcutsRecord.self, from: data),
            record.version == ShortcutsRecord.current
        else { return ShortcutsRecord() }
        return record
    }

    public func saveShortcuts(_ record: ShortcutsRecord, for scope: AccountScope) throws(ShortcutStorageError) {
        do {
            try fileSystem.write(try JSONEncoder().encode(record), to: shortcutsURL(for: scope))
        } catch {
            throw .writeFailed
        }
    }
}

/// Everything the Inbox's purchases ask the server (MAZ-291). A protocol so the queue and the
/// model are tested without a network; the app uses `APIPurchaseInboxService`.
public protocol PurchaseInboxService: Sendable {
    func capture(_ capture: WirePurchaseCapture) async throws -> WirePurchaseInboxItem
    func purchases(_ filter: PurchaseInboxFilter, before: String?) async throws -> WirePurchaseInboxPage
    func resolve(id: String, _ resolution: WirePurchaseResolution) async throws -> WirePurchaseInboxItem
    func reopen(id: String) async throws -> WirePurchaseInboxItem
    /// Split into two (contract 2.9.0): one item per source, the original first.
    func split(id: String) async throws -> [WirePurchaseInboxItem]
    func cards() async throws -> WireCardAccounts
    func replaceCards(_ cards: [WireCardAccount]) async throws -> WireCardAccounts
}

public struct APIPurchaseInboxService: PurchaseInboxService {
    private let client: APIClient
    private let sessionExpired: (@MainActor @Sendable () -> Void)?

    public init(client: APIClient, sessionExpired: (@MainActor @Sendable () -> Void)? = nil) {
        self.client = client
        self.sessionExpired = sessionExpired
    }

    private func call<Value>(_ request: () async throws -> Value) async throws -> Value {
        try await SessionExpiry.run(sessionExpired, request)
    }

    public func capture(_ capture: WirePurchaseCapture) async throws -> WirePurchaseInboxItem {
        try await call { try await client.capturePurchase(capture) }
    }
    public func purchases(_ filter: PurchaseInboxFilter, before: String?) async throws -> WirePurchaseInboxPage {
        try await call { try await client.purchaseInbox(filter, before: before) }
    }
    public func resolve(id: String, _ resolution: WirePurchaseResolution) async throws -> WirePurchaseInboxItem {
        try await call { try await client.resolvePurchase(id: id, resolution) }
    }
    public func reopen(id: String) async throws -> WirePurchaseInboxItem {
        try await call { try await client.reopenPurchase(id: id) }
    }
    public func split(id: String) async throws -> [WirePurchaseInboxItem] {
        try await call { try await client.splitPurchase(id: id).items }
    }
    public func cards() async throws -> WireCardAccounts { try await call { try await client.purchaseCards() } }
    public func replaceCards(_ cards: [WireCardAccount]) async throws -> WireCardAccounts {
        try await call { try await client.replacePurchaseCards(cards) }
    }
}

/// What an upload pass did.
public struct CaptureUploadResult: Equatable, Sendable {
    /// Captures the server now has.
    public var uploaded: [WirePurchaseInboxItem] = []
    /// Captures the server refused for good (invalid); they are dropped.
    public var dropped = 0
    /// The Inbox holds 1,000 purchases: the rest wait.
    public var inboxFull = false
    /// The pass stopped early (offline, the server failing, the session ended); the rest wait.
    public var stopped = false

    public init() {}
}

/// The Shortcuts record of every account on this device, one writer at a time: the App Intents
/// add captures and Siri expenses, the app uploads the captures and keeps the card mapping.
/// One per app process (`PennyRuntime`).
public actor ShortcutsStore {
    public nonisolated let files: LedgerFileStore
    private let now: @Sendable () -> Date
    private var continuations: [UUID: AsyncStream<AccountScope>.Continuation] = [:]
    /// The captures that saved nothing, for Settings › Shortcuts.
    public nonisolated let problems: CaptureProblemLog
    /// Skipped notifications, the text of captured ones and each source's last capture (MAZ-297).
    public nonisolated let notifications: NotificationCaptureLog

    public init(
        files: LedgerFileStore, now: @escaping @Sendable () -> Date = { Date() }, problems: CaptureProblemLog = .none,
        notifications: NotificationCaptureLog = .none
    ) {
        self.files = files
        self.now = now
        self.problems = problems
        self.notifications = notifications
    }

    /// Wording for a capture the server refused on upload (it can never succeed).
    public static let refusedOnUpload = "The server refused a captured purchase. Nothing was added."

    /// The store next to the ledgers (`LedgerFileStore.defaultDirectory`).
    public static func standard() -> ShortcutsStore {
        ShortcutsStore(files: LedgerFileStore(directory: LedgerFileStore.defaultDirectory))
    }

    /// The account whose record changed, each time one does.
    public func changes() -> AsyncStream<AccountScope> {
        let (stream, continuation) = AsyncStream<AccountScope>.makeStream(bufferingPolicy: .bufferingNewest(8))
        let id = UUID()
        continuations[id] = continuation
        continuation.onTermination = { [weak self] _ in Task { await self?.stopNotifying(id) } }
        return stream
    }

    private func stopNotifying(_ id: UUID) { continuations[id] = nil }

    public func record(for scope: AccountScope) throws(ShortcutStorageError) -> ShortcutsRecord {
        try files.loadShortcuts(scope)
    }

    private var millis: Int64 { Int64((now().timeIntervalSince1970 * 1000).rounded()) }

    private func update<Value>(
        _ scope: AccountScope, _ change: (inout ShortcutsRecord) throws(ShortcutStorageError) -> Value
    ) throws(ShortcutStorageError) -> Value {
        var record = try files.loadShortcuts(scope)
        let cutoff = millis - PurchaseCaptureRules.duplicateWindow
        record.recentTaps.removeAll { $0.capturedAt < cutoff }
        record.recentExpenses.removeAll { $0.at < cutoff }
        let value = try change(&record)
        try files.saveShortcuts(record, for: scope)
        for continuation in continuations.values { continuation.yield(scope) }
        return value
    }

    // MARK: Captures

    public enum CaptureOutcome: Equatable, Sendable {
        case queued(CapturedPurchase)
        /// The same tap was already captured: nothing new was kept.
        case duplicate(CapturedPurchase)
    }

    /// Keeps a capture to upload. The same tap within `duplicateWindow` keeps only the first.
    public func capture(_ purchase: CapturedPurchase, for scope: AccountScope) throws(ShortcutStorageError)
        -> CaptureOutcome
    {
        try update(scope) { record in
            if let first = (record.recentTaps + record.queue).first(where: {
                PurchaseCaptureRules.isSameTap($0, purchase)
            }) {
                return .duplicate(first)
            }
            record.queue.append(purchase)
            record.recentTaps.append(purchase)
            return .queued(purchase)
        }
    }

    /// The captures waiting to upload; empty when the record can't be read now.
    public func queued(for scope: AccountScope) -> [CapturedPurchase] {
        (try? files.loadShortcuts(scope).queue) ?? []
    }

    /// Uploads every waiting capture, oldest first. Each one leaves the queue once the server has
    /// it (a retry of the same key answers 200), or when it refuses it as invalid (it never
    /// could succeed). Offline, a failing server, a full Inbox or an ended session stop the pass.
    public func upload(for scope: AccountScope, using service: any PurchaseInboxService) async -> CaptureUploadResult {
        var result = CaptureUploadResult()
        for purchase in queued(for: scope) {
            do {
                let item = try await service.capture(purchase.upload)
                result.uploaded.append(item)
                try? update(scope) { record in record.queue.removeAll { $0.idempotencyKey == purchase.idempotencyKey } }
            } catch let error as APIError where error.code == .purchaseInboxFull {
                result.inboxFull = true
                return result
            } catch let error as APIError
                where error.status == 400 || error.code == .purchaseInboxInvalidCapture || isInvalidRequest(error)
            {
                result.dropped += 1
                try? update(scope) { record in record.queue.removeAll { $0.idempotencyKey == purchase.idempotencyKey } }
                problems.record(CaptureProblem(at: now(), message: Self.refusedOnUpload))
            } catch {
                result.stopped = true
                return result
            }
        }
        return result
    }

    private func isInvalidRequest(_ error: APIError) -> Bool {
        if case .invalidRequest = error { return true }
        return false
    }

    // MARK: Siri

    /// The expense Siri added for the same request within `duplicateWindow`, if any.
    public func recentExpense(fingerprint: String, for scope: AccountScope) throws(ShortcutStorageError)
        -> RecentShortcutExpense?
    {
        let cutoff = millis - PurchaseCaptureRules.duplicateWindow
        return try files.loadShortcuts(scope).recentExpenses.last { $0.fingerprint == fingerprint && $0.at >= cutoff }
    }

    public func rememberExpense(entryId: String, fingerprint: String, for scope: AccountScope)
        throws(ShortcutStorageError)
    {
        let at = millis
        try update(scope) { record in
            record.recentExpenses.append(RecentShortcutExpense(entryId: entryId, fingerprint: fingerprint, at: at))
        }
    }

    public func forgetExpense(entryId: String, for scope: AccountScope) {
        try? update(scope) { record in record.recentExpenses.removeAll { $0.entryId == entryId } }
    }

    // MARK: Settings

    public func keepCards(_ cards: [WireCardAccount], for scope: AccountScope) {
        try? update(scope) { record in record.cards = cards }
    }

    public func setDefaultCategory(_ id: String?, for scope: AccountScope) throws(ShortcutStorageError) {
        try update(scope) { record in record.defaultCategoryId = id }
    }
}
