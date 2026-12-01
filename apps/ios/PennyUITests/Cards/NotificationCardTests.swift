import Foundation
import PennyAccessibility
import XCTest

private typealias Purchases = AccessibilityID.PurchaseInbox

/// The MAZ-297 cards of purchases captured from notifications, captured with the other cards
/// (`CardCaptureTests`, Cards plan). Monday, November 9, 9:41 AM in Toronto. Every notification
/// goes through the real Capture from notification action (`PENNY_TEST_CAPTURES`) and uploads to
/// the real API, which merges Sample Cafe from Wallet and Wealthsimple; Mill St. Coffee is an
/// Apple Pay tap through Capture purchase. Every merchant, amount and text is made up.
extension CardCaptureTests {
    static let notificationNow = "2026-11-09T14:41:00Z"
    static let notificationToday = "2026-11-09"
    static let notifications = """
        [{"merchant":"Mill St. Coffee","amount":"6.75","currency":"CAD","card":"Visa ··4412","at":"2026-11-09T13:05:00Z"},\
        {"source":"other","app":"Amex","title":"Your statement is ready","body":"Sign in to see this month's statement.",\
        "at":"2026-11-08T20:00:00Z"},\
        {"source":"other","app":"Amex","title":"Payment received",\
        "body":"Thank you. We received your payment of $250.00.","at":"2026-11-09T12:15:00Z"},\
        {"source":"wallet","title":"Sample Card","subtitle":"Corner Market","body":"Declined · $41.07",\
        "at":"2026-11-09T13:18:00Z"},\
        {"source":"wallet","title":"Visa ··4412","subtitle":"Corner Market","body":"$41.07","at":"2026-11-09T13:20:00Z"},\
        {"source":"other","app":"Amex","title":"Northside Books","body":"A charge of $23.50 was made on your card.",\
        "at":"2026-11-09T13:52:00Z"},\
        {"source":"wealthsimple","title":"SAMPLE BOOKSHOP","body":"You got a refund of $18.00 on your credit card.",\
        "at":"2026-11-09T14:02:00Z"},\
        {"source":"wallet","title":"Sample Card","subtitle":"Sample Cafe","body":"$12.34","at":"2026-11-09T14:12:00Z"},\
        {"source":"wealthsimple","title":"SAMPLE CAFE","body":"You spent $12.34 with your credit card.",\
        "at":"2026-11-09T14:13:00Z"}]
        """

    /// Moves the server to the card's morning, adds Amex, Shopping and Groceries, the entries each
    /// merchant's category comes from, and maps Visa ··4412 and Amex ··1008 (Sample Card isn't).
    @MainActor static func seedNotifications(_ stack: Stack, _ seed: SeedContext?) async throws {
        guard let token = try seed?.user("alex").token else { return }
        try await stack.setClock(notificationNow)
        try await stack.updateLedger(token: token) { ledger in
            var accounts = ledger["accounts"] as? [[String: Any]] ?? []
            accounts.append(["id": "amex", "name": "Amex", "type": "credit"])
            ledger["accounts"] = accounts
            var categories = ledger["categories"] as? [[String: Any]] ?? []
            categories.append([
                "id": "shopping", "name": "Shopping", "icon": "bag-handle-outline", "color": "#A0714F",
                "kind": "expense",
            ])
            categories.append([
                "id": "groceries", "name": "Groceries", "icon": "basket-outline", "color": "#1FA29A", "kind": "expense",
            ])
            ledger["categories"] = categories
            var transactions = ledger["transactions"] as? [[String: Any]] ?? []
            for (id, title, category) in [
                ("n-cafe", "Sample Cafe", "food"), ("n-books", "Northside Books", "shopping"),
                ("n-market", "Corner Market", "groceries"), ("n-coffee", "Mill St. Coffee", "food"),
            ] {
                transactions.append([
                    "id": id, "title": title, "kind": "expense", "total": 500, "share": 500, "categoryId": category,
                    "date": "2026-10-20", "note": "", "accountId": "card",
                ])
            }
            ledger["transactions"] = transactions
        }
        _ = try await stack.api(
            "PUT", "/api/purchase-inbox/cards",
            body: [
                "cards": [["card": "Visa ··4412", "accountId": "card"], ["card": "Amex ··1008", "accountId": "amex"]]
            ], token: token)
    }

    @MainActor
    func notificationCard(_ id: String, note: String? = nil, open: (CardContext) async throws -> Void) async throws {
        try await card(
            id, freshSeedPerAppearance: true, note: note, today: Self.notificationToday, now: Self.notificationNow,
            captures: Self.notifications, prepare: { stack, seed in try await Self.seedNotifications(stack, seed) },
            open: open)
    }

    /// Waits until the captures reached the server and Sample Cafe shows merged.
    @MainActor
    func waitForMerged(_ card: CardContext) async throws {
        for _ in 0..<40 {
            let page = try await card.stack.api(
                "GET", "/api/purchase-inbox?status=to_review", token: try card.seed?.user("alex").token ?? "")
            let items = page["items"] as? [[String: Any]] ?? []
            if items.count == 4, items.contains(where: { ($0["sources"] as? [Any])?.count == 2 }) { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        throw UIExpectationFailed(description: "the notifications didn't reach the server merged")
    }

    static let notificationNoReceipts =
        "The test stack has no emailed receipts (the receipt Inbox has no seeds), so Mill St. Coffee matches none"

    @MainActor
    private func openShortcuts(_ card: CardContext) throws {
        try card.penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try card.penny.wait(for: Purchases.notificationSource("wallet"), timeout: 20)
    }

    // MARK: iPhone

    @MainActor
    func test_whenSeeded_IphoneNotificationSettings_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-settings") { card in
            try await waitForMerged(card)
            try openShortcuts(card)
            try card.penny.wait(for: Purchases.seenCard("samplecard"), timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationSetupWallet_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-setup-wallet") { card in
            try openShortcuts(card)
            try card.penny.tap(Purchases.notificationSource("wallet"))
            try card.penny.wait(for: Purchases.notificationSetupScreen)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationSetupWealthsimple_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-setup-wealthsimple") { card in
            try openShortcuts(card)
            try card.penny.tap(Purchases.notificationSource("wealthsimple"))
            try card.penny.wait(for: Purchases.notificationSetupScreen)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationSetupOther_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-setup-other") { card in
            try openShortcuts(card)
            try card.penny.tap(Purchases.notificationSource("other"))
            try card.penny.wait(for: Purchases.notificationSetupScreen)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationInbox_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-inbox", note: Self.notificationNoReceipts) { card in
            try await waitForMerged(card)
            try card.openPurchaseInbox()
            try card.penny.wait(for: Purchases.merged, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationMerged_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-merged") { card in
            try await waitForMerged(card)
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Sample Cafe")
            // Up to the Sources, as the card shows them (slow swipes, which tap nothing).
            let split = try card.penny.wait(for: Purchases.splitSources, timeout: 20)
            let sheet = try card.penny.wait(for: Purchases.purchaseScreen)
            for _ in 0..<4 where split.frame.minY > card.app.frame.height * 0.4 {
                sheet.swipeUp(velocity: .slow)
            }
        }
    }

    @MainActor
    func test_whenSeeded_IphoneNotificationSkipped_ShouldBeCaptured() async throws {
        try await notificationCard("iphone-notification-skipped") { card in
            try openShortcuts(card)
            try card.penny.tap(Purchases.skipped)
            try card.penny.wait(for: Purchases.skippedScreen)
        }
    }

    // MARK: iPad

    @MainActor
    func test_whenSeeded_IpadNotificationSettings_ShouldBeCaptured() async throws {
        try await notificationCard("ipad-notification-settings") { card in
            try await waitForMerged(card)
            try openShortcuts(card)
            try card.penny.wait(for: Purchases.seenCard("samplecard"), timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IpadNotificationInbox_ShouldBeCaptured() async throws {
        try await notificationCard("ipad-notification-inbox", note: Self.notificationNoReceipts) { card in
            try await waitForMerged(card)
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Sample Cafe")
            try card.penny.wait(for: Purchases.splitSources, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IpadNotificationSkipped_ShouldBeCaptured() async throws {
        try await notificationCard("ipad-notification-skipped") { card in
            try openShortcuts(card)
            try card.penny.tap(Purchases.skipped)
            try card.penny.wait(for: Purchases.skippedScreen)
        }
    }
}
