import Foundation
import PennyAccessibility
import XCTest

private typealias Purchases = AccessibilityID.PurchaseInbox
private typealias Inbox = AccessibilityID.ReceiptInbox

/// Capture from notification (MAZ-297) against the real .NET API and PostgreSQL. The notifications
/// go through the action's own work (`PENNY_TEST_CAPTURES` entries with a `source`: the Shortcuts
/// app and its App Notification automation can't be driven from a UI test). Made-up merchants
/// and amounts only.
final class NotificationCaptureJourneyTests: PennyUITestCase {
    /// A merchant per run and device, so parallel iPhone and iPad runs never see each other's.
    @MainActor private var cafe: String { "Sample Cafe \(Device.name)" }

    @MainActor private func purchases(_ account: TestAccount) async throws -> [[String: Any]] {
        let page = try await stack().api("GET", "/api/purchase-inbox?status=to_review", token: account.token)
        return page["items"] as? [[String: Any]] ?? []
    }

    @MainActor private func openInbox(_ penny: Penny) throws {
        if Device.isPad {
            try penny.sidebarRow(AccessibilityID.Sidebar.item("inbox")).tap()
        } else {
            try penny.openHome()
            try penny.tap(Inbox.homeRow, timeout: 30)
        }
        try penny.wait(for: Inbox.inboxScreen)
    }

    /// The same purchase from Wallet and Wealthsimple a minute apart becomes one draft listing both
    /// sources, the same Wallet notification twice is kept once, and a refund is skipped and listed
    /// in Settings › Shortcuts. Split into two gives one draft per source.
    @MainActor
    func test_whenWalletAndWealthsimpleNotifyOfOnePurchase_Inbox_ShouldMergeThemAndSplitThem() async throws {
        let account = try await makeAccount("notification-capture")
        var options = LaunchOptions()
        options.captures = """
            [{"source":"wallet","title":"Sample Card","subtitle":"\(cafe)","body":"$12.34","at":"2026-10-15T11:12:00Z"},\
            {"source":"wallet","title":"Sample Card","subtitle":"\(cafe)","body":"$12.34","at":"2026-10-15T11:12:05Z"},\
            {"source":"wealthsimple","title":"\(cafe.uppercased())","body":"You spent $12.34 with your credit card.",\
            "at":"2026-10-15T11:13:00Z"},\
            {"source":"wealthsimple","title":"SAMPLE BOOKSHOP","body":"You got a refund of $18.00 on your credit card.",\
            "at":"2026-10-15T11:14:00Z"}]
            """
        let penny = try await launch(options)
        try penny.signIn(email: account.email, password: account.password)

        // The server holds one purchase with both sources.
        var waiting: [[String: Any]] = []
        for _ in 0..<30 {
            waiting = try await purchases(account)
            if waiting.count == 1, (waiting.first?["sources"] as? [[String: Any]])?.count == 2 { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(waiting.count, 1, "the same purchase from two sources is one draft")
        let merged = try XCTUnwrap(waiting.first)
        let id = try XCTUnwrap(merged["id"] as? String)
        XCTAssertEqual(merged["merchant"] as? String, cafe)
        XCTAssertEqual(merged["card"] as? String, "Sample Card")
        XCTAssertEqual(
            (merged["sources"] as? [[String: Any]])?.compactMap { $0["source"] as? String }, ["wallet", "wealthsimple"])

        try openInbox(penny)
        try penny.wait(for: Purchases.row(id), timeout: 30)
        if !Device.isPad { try penny.wait(for: Purchases.merged) }
        screenshot("inbox-notification-merged")
        try penny.tap(Purchases.row(id))
        let split = penny.element(Purchases.splitSources)
        for _ in 0..<6 where !(split.exists && split.isHittable) { penny.app.swipeUp() }
        screenshot("purchase-notification-sources")
        try penny.tap(Purchases.splitSources)
        for _ in 0..<30 {
            waiting = try await purchases(account)
            if waiting.count == 2 { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(waiting.count, 2, "Split into two gives one draft per source")
        XCTAssertTrue(waiting.allSatisfy { ($0["sources"] as? [[String: Any]])?.count == 1 })
        if !Device.isPad { try penny.tap(Purchases.close) }

        // The refund was skipped, with its text, on this device only.
        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try penny.tap(Purchases.skipped, timeout: 20)
        try penny.wait(for: Purchases.skippedScreen)
        XCTAssertTrue(penny.app.staticTexts["Refunds aren't captured."].waitForExistence(timeout: 10))
        try penny.tap(Purchases.clearSkipped)
        XCTAssertTrue(penny.app.staticTexts["No skipped notifications."].waitForExistence(timeout: 10))
    }
}
