import PennyDomain
import Testing

/// The Inbox's place in the shell (MAZ-291): its iPad sidebar row and the evening reminder.
@Suite("Inbox route and reminder")
struct PurchaseInboxRouteTests {
    @Test("whenTheSidebarInboxIsChosen_ShellRoute_ShouldShowTheInboxOnHomesStack")
    func sidebarInbox() {
        var route = ShellRoute()
        route.sidebarSelection = .inbox
        #expect(route.tab == .home)
        #expect(route.path(for: .home) == [.receiptInbox(itemID: nil)])
        #expect(route.sidebarSelection == .inbox)
        // Home's own row leaves the Inbox, which has a row of its own.
        route.sidebarSelection = .tab(.home)
        #expect(route.path(for: .home).isEmpty)
        #expect(SettingsRoute.shortcuts.title == "Shortcuts")
        #expect(SettingsRoute.receiptInbox.title == "Inbox")
    }

    @Test("whenTheReminderIsOpened_NotificationTarget_ShouldOpenTheInbox")
    func reminder() {
        let target = NotificationTarget(userInfo: PurchaseNudgeNotification().userInfo)
        #expect(target == .purchaseNudge(PurchaseNudgeNotification()))
        #expect(target?.deepLink == .receiptInbox(itemID: nil))
        // Mixed with another payload's keys, it is no target.
        var mixed: [AnyHashable: Any] = PurchaseNudgeNotification().userInfo
        mixed["householdId"] = "h-1"
        #expect(NotificationTarget(userInfo: mixed) == nil)
        #expect(NotificationTarget(userInfo: ["penny": "other"]) == nil)
    }
}
