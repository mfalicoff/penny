public import Foundation
public import Observation
public import PennyData
import PennyDomain

#if canImport(UserNotifications)
    import UserNotifications
#endif

/// The notification center as the purchases reminder and the app icon's badge use it (MAZ-291):
/// local notifications only, behind a protocol so scheduling is tested without the system.
nonisolated public protocol PurchaseNudgeCenter: Sendable {
    func permission() async -> PushPermission
    /// Shows the system prompt (once per install). True if allowed.
    func requestPermission() async -> Bool
    func pendingIdentifiers() async -> [String]
    func schedule(identifier: String, body: String, at when: DateComponents, badge: Int) async throws
    func removePending(_ identifiers: [String]) async
    /// The number on Penny's app icon; 0 removes it. Nothing happens without permission.
    func setBadge(_ count: Int) async
}

#if canImport(UserNotifications)
    nonisolated public struct SystemPurchaseNudgeCenter: PurchaseNudgeCenter {
        public init() {}

        public func permission() async -> PushPermission {
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: .notDetermined
            case .denied: .denied
            default: .allowed
            }
        }

        public func requestPermission() async -> Bool {
            (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]))
                ?? false
        }

        public func pendingIdentifiers() async -> [String] {
            await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
        }

        public func schedule(identifier: String, body: String, at when: DateComponents, badge: Int) async throws {
            let content = UNMutableNotificationContent()
            // No title: Penny's name is the header. The body is a count unless the person opted in.
            content.body = body
            content.sound = .default
            content.badge = NSNumber(value: badge)
            content.userInfo = PurchaseNudgeNotification().userInfo
            let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        }

        public func removePending(_ identifiers: [String]) async {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
        }

        public func setBadge(_ count: Int) async {
            guard await permission() == .allowed else { return }
            try? await UNUserNotificationCenter.current().setBadgeCount(count)
        }
    }
#endif

/// Settings › Purchases to review (`iphone-capture-nudge-setting`, MAZ-291) and the Inbox's count
/// on Penny's app icon (`iphone-home-inbox-badge`). Kept on this device.
///
/// - The reminder is opt-in: one quiet notification at 8 PM, only while Apple Pay purchases wait,
///   never when you pay (`iphone-capture-nudge-notification`). It says "3 purchases to review";
///   merchants and amounts only when the person turns them on, since they show on the Lock Screen.
/// - A scheduled notification can't change its text, so it is scheduled again whenever the count
///   changes and each time Penny becomes active; with nothing waiting it is removed.
/// - The badge is one count: purchases to review plus receipts to attach.
@MainActor
@Observable
public final class PurchaseNudge {
    public private(set) var notifies: Bool
    public private(set) var showsDetails: Bool
    /// The person turned the switch on and notifications are off for Penny in iOS Settings.
    public private(set) var permissionDenied = false

    @ObservationIgnored private let defaults: UserDefaults?
    @ObservationIgnored private let center: (any PurchaseNudgeCenter)?
    @ObservationIgnored private var lastBadge: Int?

    static let notifiesKey = "penny.purchaseNudge.notifies"
    static let detailsKey = "penny.purchaseNudge.details"
    static let identifier = "penny.purchaseNudge"
    /// 8 PM local time.
    nonisolated static let hour = 20

    public init(defaults: UserDefaults?, center: (any PurchaseNudgeCenter)?) {
        self.defaults = defaults
        self.center = center
        notifies = center != nil && (defaults?.bool(forKey: Self.notifiesKey) ?? false)
        showsDetails = defaults?.bool(forKey: Self.detailsKey) ?? false
    }

    #if canImport(UserNotifications)
        public static func live() -> PurchaseNudge {
            PurchaseNudge(defaults: .standard, center: SystemPurchaseNudgeCenter())
        }
    #endif

    public var offersNotification: Bool { center != nil }

    /// The switch. On asks for permission when iOS hasn't asked yet; denied leaves it off.
    public func setNotifies(
        _ on: Bool, waiting: [WirePurchaseInboxItem], home: String, now: Date, calendar: Calendar = .current
    ) async {
        guard let center else { return }
        guard on else {
            store(false, key: Self.notifiesKey)
            notifies = false
            permissionDenied = false
            await center.removePending([Self.identifier])
            return
        }
        var permission = await center.permission()
        if permission == .notDetermined {
            permission = await center.requestPermission() ? .allowed : .denied
        }
        guard permission == .allowed else {
            permissionDenied = true
            store(false, key: Self.notifiesKey)
            notifies = false
            return
        }
        permissionDenied = false
        store(true, key: Self.notifiesKey)
        notifies = true
        await reschedule(waiting: waiting, home: home, now: now, calendar: calendar)
    }

    public func setShowsDetails(_ on: Bool, waiting: [WirePurchaseInboxItem], home: String, now: Date) async {
        store(on, key: Self.detailsKey)
        showsDetails = on
        await reschedule(waiting: waiting, home: home, now: now)
    }

    /// Replaces the pending reminder: tonight at 8 PM (tomorrow once it's past), only while
    /// purchases wait.
    public func reschedule(
        waiting: [WirePurchaseInboxItem], home: String, now: Date, badge: Int? = nil, calendar: Calendar = .current
    ) async {
        guard let center else { return }
        await center.removePending([Self.identifier])
        guard notifies, !waiting.isEmpty else { return }
        if await center.permission() == .denied {
            permissionDenied = true
            store(false, key: Self.notifiesKey)
            notifies = false
            return
        }
        try? await center.schedule(
            identifier: Self.identifier, body: Self.body(waiting, home: home, details: showsDetails),
            at: Self.next(after: now, calendar: calendar), badge: badge ?? waiting.count)
    }

    /// The app icon's number. Only sent when it changes.
    public func setBadge(_ count: Int) async {
        guard let center, lastBadge != count else { return }
        lastBadge = count
        await center.setBadge(count)
    }

    /// "3 purchases to review", or with details "Mill St. Coffee $6.75, Esso $62.30 and 1 more".
    static func body(_ waiting: [WirePurchaseInboxItem], home: String, details: Bool) -> String {
        let count = PurchaseInboxRules.countLabel(waiting.count)
        guard details else { return count }
        let named = waiting.prefix(2).map {
            "\($0.merchant) \(CurrencyText.amount($0.amount, code: $0.currency, home: home))"
        }
        let more = waiting.count - named.count
        let list = named.joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
        return "\(count): \(list)"
    }

    /// The next 8 PM: today's when it's before, otherwise tomorrow's.
    nonisolated static func next(after now: Date, calendar: Calendar) -> DateComponents {
        let today = calendar.dateComponents([.year, .month, .day, .hour], from: now)
        let day: Date
        if (today.hour ?? 0) < hour {
            day = now
        } else {
            day = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        }
        var when = calendar.dateComponents([.year, .month, .day], from: day)
        when.hour = hour
        when.minute = 0
        return when
    }

    private func store(_ on: Bool, key: String) {
        defaults?.set(on, forKey: key)
    }
}
