import CryptoKit
public import Foundation

/// The app a purchase notification came from, as Capture from notification's Source (MAZ-297).
public enum NotificationSource: String, Codable, CaseIterable, Hashable, Sendable {
    case wallet
    case wealthsimple
    case other

    public var kind: PurchaseSourceKind {
        switch self {
        case .wallet: .wallet
        case .wealthsimple: .wealthsimple
        case .other: .other
        }
    }
}

/// What iOS 27's "When I receive a notification from [App]" automation hands the action: the
/// notification's Title, Subtitle and Body. Kept on this device only, never synced or logged.
public struct ReceivedNotification: Codable, Equatable, Hashable, Sendable {
    public var title: String?
    public var subtitle: String?
    public var body: String?

    public init(title: String?, subtitle: String?, body: String?) {
        self.title = Self.clean(title)
        self.subtitle = Self.clean(subtitle)
        self.body = Self.clean(body)
    }

    /// Trimmed, nil when empty, and at most 500 characters (a notification is short; the rest is
    /// never needed).
    private static func clean(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(500))
    }

    public var isEmpty: Bool { title == nil && subtitle == nil && body == nil }

    /// Every line, for the skip words.
    var all: String { [title, subtitle, body].compactMap(\.self).joined(separator: "\n") }
}

/// Why a notification saved nothing.
public enum NotificationSkipReason: String, Codable, CaseIterable, Hashable, Sendable {
    case refund
    case declined
    /// A payment to the card, or a deposit received.
    case payment
    /// A statement, a balance or a marketing message.
    case notPurchase = "not_purchase"
    case noAmount = "no_amount"

    /// Not a purchase at all, rather than one Penny couldn't read.
    public var isNotAPurchase: Bool { self != .noAmount }

    /// The skipped list's title: "A refund".
    public var title: String {
        switch self {
        case .refund: "A refund"
        case .declined: "Declined"
        case .payment: "A payment"
        case .notPurchase: "Not a purchase"
        case .noAmount: "No amount"
        }
    }

    /// Its line: "Refunds aren't captured."
    public var detail: String {
        switch self {
        case .refund: "Refunds aren't captured."
        case .declined: "Nothing was charged."
        case .payment: "A payment to your card, not a purchase."
        case .notPurchase: "A statement or a message, not a purchase."
        case .noAmount: "Penny found no amount in the text."
        }
    }

    /// For Settings' summary: "a refund", "a decline".
    public var noun: String {
        switch self {
        case .refund: "a refund"
        case .declined: "a decline"
        case .payment: "a payment"
        case .notPurchase: "a message"
        case .noAmount: "one with no amount"
        }
    }
}

/// What Penny read in a notification: a purchase to keep, or why it isn't one.
public enum NotificationReading: Equatable, Sendable {
    case purchase(merchant: String, amount: Decimal, currency: String, card: String?)
    case skip(NotificationSkipReason)
}

/// The rules per source, from the owner's samples on MAZ-297 (with made-up values here):
///
/// - **Wallet:** Title "Sample Card" is the card, Subtitle "Sample Cafe" the merchant, Body
///   "$12.34" the amount.
/// - **Wealthsimple:** Title "SAMPLE CAFE" is the merchant (in capitals: Penny writes it "Sample
///   Cafe"), Body "You spent $12.34 with your credit card." holds the amount, and the card is
///   "Wealthsimple credit card".
/// - **Any other app** (Amex, until a sample arrives): the first money amount in the Body, else
///   the Subtitle; the merchant from the Title, else the Subtitle; the card is the app's name.
///
/// Refunds, declines, payments or deposits received, statements and texts with no amount are
/// skipped with their reason.
public enum NotificationCaptureRules {
    public static let wealthsimpleCard = "Wealthsimple credit card"

    public static func read(
        _ notification: ReceivedNotification, from source: NotificationSource, app: String? = nil,
        preferred: [String], locale: Locale = .current
    ) -> NotificationReading {
        // A statement or a message only counts as one when it holds an amount; without one it's
        // a text Penny couldn't read, like any other.
        let reason = skipReason(notification.all)
        if let reason, reason != .notPurchase { return .skip(reason) }
        let amountText: String?
        let merchant: String?
        let card: String?
        switch source {
        case .wallet:
            amountText = notification.body
            merchant = notification.subtitle ?? notification.title
            card = notification.subtitle == nil ? nil : notification.title
        case .wealthsimple:
            amountText = notification.body ?? notification.subtitle
            merchant = notification.title
            card = wealthsimpleCard
        case .other:
            amountText = [notification.body, notification.subtitle].compactMap(\.self).first {
                CaptureAmountText.parse($0, preferred: preferred, locale: locale) != nil
            }
            merchant = notification.title ?? notification.subtitle
            card = app.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        guard let amountText, let parsed = CaptureAmountText.parse(amountText, preferred: preferred, locale: locale)
        else { return .skip(.noAmount) }
        if let reason { return .skip(reason) }
        guard parsed.amount > 0 else { return .skip(.refund) }
        return .purchase(
            merchant: displayMerchant(merchant ?? ""), amount: parsed.amount, currency: parsed.currency, card: card)
    }

    /// The reason a text isn't a purchase, from its words (English and French, as Penny's people
    /// read them); nil when nothing says so.
    public static func skipReason(_ text: String) -> NotificationSkipReason? {
        let words = text.lowercased().folding(options: .diacriticInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        func has(_ any: [String]) -> Bool { any.contains { words.contains($0) } }
        if has(["declined", "decline", "was denied", "refusee"]) { return .declined }
        if has(["refund", "rembourse", "reversed", "reversal", "returned to your", "credited to your"]) {
            return .refund
        }
        if has([
            "payment received", "received your payment", "payment posted", "thank you for your payment",
            "paiement recu", "deposit", "you received", "vous avez recu",
        ]) {
            return .payment
        }
        if has(["statement", "releve", "your balance", "special offer", "promo"]) { return .notPurchase }
        return nil
    }

    /// A merchant written in capitals ("SAMPLE CAFE") as "Sample Cafe"; any other spelling as is.
    public static func displayMerchant(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PurchaseSources.isShouting(trimmed) else { return trimmed }
        return trimmed.lowercased().capitalized(with: Locale(identifier: "en_US_POSIX"))
    }

    /// The idempotency key of a notification captured at `at`: `ios:n:`, a digest of its source
    /// and text, and the time, so a retried upload of it is kept once on the server, and two real
    /// purchases with the same words stay two. At most 64 characters.
    public static func key(
        _ notification: ReceivedNotification, from source: NotificationSource, app: String?, at millis: Int64
    ) -> String {
        let text = [
            source.rawValue, app?.lowercased() ?? "", notification.title ?? "", notification.subtitle ?? "",
            notification.body ?? "",
        ].joined(separator: "\u{1F}")
        return "ios:n:\(digest(text)):\(String(millis, radix: 36))"
    }

    /// 24 hex characters of the text's SHA-256.
    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// A notification Penny didn't save, for Settings › Shortcuts › Skipped notifications.
public struct SkippedNotification: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var at: Date
    public var source: NotificationSource
    public var app: String?
    public var reason: NotificationSkipReason
    public var received: ReceivedNotification

    public init(
        id: String = UUID().uuidString, at: Date, source: NotificationSource, app: String?,
        reason: NotificationSkipReason, received: ReceivedNotification
    ) {
        self.id = id
        self.at = at
        self.source = source
        self.app = app
        self.reason = reason
        self.received = received
    }

    /// The badge's words.
    public var sourceName: String { PurchaseSources.name(source.kind, app: app) }
}

/// What Capture from notification keeps on this device only (MAZ-297): the skipped notifications
/// with their text (the last 20, each for 30 days), the text of each captured notification by
/// its idempotency key (for a merged purchase's Sources, 30 days), and the time of the last
/// capture from each source and the other apps seen, for Settings' status. Nothing here is synced,
/// logged or sent to telemetry. Device-wide (a skip happens before any account is asked), in the
/// app's own defaults.
public struct NotificationCaptureLog: Sendable {
    private let suiteName: String?
    private let enabled: Bool
    static let key = "penny.shortcuts.notifications.v1"
    public static let skippedLimit = 20
    static let receivedLimit = 200
    public static let keptFor: TimeInterval = 30 * 24 * 60 * 60

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
        enabled = true
    }

    private init(disabled: Void) {
        suiteName = nil
        enabled = false
    }

    /// Keeps nothing (previews).
    public static let none = NotificationCaptureLog(disabled: ())

    struct Received: Codable, Equatable {
        var key: String
        var at: Date
        var text: ReceivedNotification
    }

    struct State: Codable, Equatable {
        var skipped: [SkippedNotification] = []
        var received: [Received] = []
        /// `PurchaseSourceKind` raw value → the last capture.
        var lastCapture: [String: Date] = [:]
        /// Other apps seen, the newest first.
        var otherApps: [String] = []
    }

    private var defaults: UserDefaults? {
        guard enabled else { return nil }
        return suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private func load(now: Date) -> State {
        guard let data = defaults?.data(forKey: Self.key),
            var state = try? JSONDecoder().decode(State.self, from: data)
        else { return State() }
        let cutoff = now.addingTimeInterval(-Self.keptFor)
        state.skipped.removeAll { $0.at < cutoff }
        state.received.removeAll { $0.at < cutoff }
        return state
    }

    private func change(now: Date, _ edit: (inout State) -> Void) {
        guard enabled else { return }
        var state = load(now: now)
        edit(&state)
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults?.set(data, forKey: Self.key)
    }

    public func skipped(_ skip: SkippedNotification) {
        change(now: skip.at) { state in
            state.skipped.insert(skip, at: 0)
            state.skipped.sort { $0.at > $1.at }
            if state.skipped.count > Self.skippedLimit {
                state.skipped.removeLast(state.skipped.count - Self.skippedLimit)
            }
        }
    }

    /// A capture Penny kept: its text for the purchase's Sources, and the source's status.
    public func captured(key: String, source: PurchaseSourceKind, app: String?, text: ReceivedNotification?, at: Date) {
        change(now: at) { state in
            if let text, !state.received.contains(where: { $0.key == key }) {
                state.received.append(Received(key: key, at: at, text: text))
                if state.received.count > Self.receivedLimit {
                    state.received.removeFirst(state.received.count - Self.receivedLimit)
                }
            }
            state.lastCapture[source.rawValue] = max(at, state.lastCapture[source.rawValue] ?? at)
            if source == .other, let app, !app.isEmpty {
                state.otherApps.removeAll { $0.lowercased() == app.lowercased() }
                state.otherApps.insert(app, at: 0)
            }
        }
    }

    /// Skipped notifications, newest first.
    public func skippedList(now: Date = Date()) -> [SkippedNotification] { load(now: now).skipped }

    /// The text this device received for a source of a purchase.
    public func text(forKey key: String, now: Date = Date()) -> ReceivedNotification? {
        load(now: now).received.first { $0.key == key }?.text
    }

    public func lastCapture(_ source: PurchaseSourceKind, now: Date = Date()) -> Date? {
        load(now: now).lastCapture[source.rawValue]
    }

    /// Other apps set up, the newest first ("Amex").
    public func otherApps(now: Date = Date()) -> [String] { load(now: now).otherApps }

    public func clearSkipped(now: Date = Date()) {
        change(now: now) { $0.skipped.removeAll() }
    }

    public func clear() { defaults?.removeObject(forKey: Self.key) }
}
