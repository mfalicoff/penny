/// The evening "purchases to review" reminder (MAZ-291): a local notification Penny schedules
/// itself, only while Apple Pay purchases wait. Opening it shows the Inbox.
public struct PurchaseNudgeNotification: Equatable, Hashable, Sendable {
    public init() {}

    /// Reads a notification's `userInfo`. Nil unless it is the nudge's payload alone.
    public init?(userInfo: [AnyHashable: Any]) {
        guard userInfo[Self.key] as? String == Self.value else { return nil }
        let others =
            NotificationTarget.householdKeys + [
                ReceiptInboxNotification.key, RecapNotification.key, RenewalNotification.key,
            ]
        guard !others.contains(where: { userInfo[$0] != nil }) else { return nil }
    }

    static let key = "penny"
    static let value = "purchasesToReview"

    /// The payload Penny schedules.
    public var userInfo: [String: String] { [Self.key: Self.value] }

    public var deepLink: DeepLink { .receiptInbox(itemID: nil) }
}
