import Foundation
import PennyAccessibility
import XCTest

private typealias Purchases = AccessibilityID.PurchaseInbox
private typealias Inbox = AccessibilityID.ReceiptInbox

/// The MAZ-291 cards of Apple Pay purchases in the Inbox and Siri, captured with the other cards
/// (`CardCaptureTests`, Cards plan). The purchases and the card mapping go through the real API
/// before the app starts (`seedPurchases`): Mill St. Coffee (Visa, today), Metro (Visa, yesterday),
/// Steam (Amex, in US dollars), and Esso, which the Capture purchase action keeps on the device
/// while the server can't take it ("Not synced yet"). The day is Monday, November 9.
///
/// Known limits of the test stack, recorded with the verdicts: it has no emailed receipts (the
/// receipt Inbox has no seeds), and it doesn't fetch exchange rates.
extension CardCaptureTests {
    static let purchaseToday = "2026-11-09"
    static let purchaseNow = "2026-11-09T17:00:00Z"
    static let espresso = """
        [{"merchant":"Esso","amount":"62.30","currency":"CAD","card":"Mastercard ··7781","at":"2026-11-09T12:40:00Z"}]
        """

    /// Moves the server to November 9, adds Amex and Mastercard to alex's accounts, maps Visa ··4412
    /// and Amex ··1008, captures Mill St. Coffee, Metro and Steam, adds a Coffee entry today (the
    /// match), and keeps captures from reaching the server so Esso stays on the device.
    @MainActor static func seedPurchases(_ stack: Stack, _ seed: SeedContext?, keepsCapturesLocal: Bool = true)
        async throws
    {
        guard let token = try seed?.user("alex").token else { return }
        try await stack.setClock(purchaseNow)
        try await stack.updateLedger(token: token) { ledger in
            var accounts = ledger["accounts"] as? [[String: Any]] ?? []
            accounts.append(["id": "amex", "name": "Amex", "type": "credit"])
            accounts.append(["id": "mc", "name": "Mastercard", "type": "credit"])
            ledger["accounts"] = accounts
            var transactions = ledger["transactions"] as? [[String: Any]] ?? []
            transactions.append([
                "id": "c-coffee-today", "title": "Coffee", "kind": "expense", "total": 675, "share": 675,
                "categoryId": "food", "date": purchaseToday, "note": "", "accountId": "card",
            ])
            transactions.append([
                "id": "c-steam-before", "title": "Steam", "kind": "expense", "total": 2200, "share": 2200,
                "categoryId": "fun", "date": "2026-10-20", "note": "", "accountId": "amex",
            ])
            ledger["transactions"] = transactions
        }
        _ = try await stack.api(
            "PUT", "/api/purchase-inbox/cards",
            body: [
                "cards": [["card": "Visa ··4412", "accountId": "card"], ["card": "Amex ··1008", "accountId": "amex"]]
            ], token: token)
        let purchases: [(String, Int, String, String, String)] = [
            ("Steam", 3499, "USD", "Amex ··1008", "2026-11-08T02:14:00Z"),
            ("Metro", 5418, "CAD", "Visa ··4412", "2026-11-08T23:40:00Z"),
            ("Mill St. Coffee", 675, "CAD", "Visa ··4412", "2026-11-09T13:05:00Z"),
        ]
        for (merchant, amount, currency, card, at) in purchases {
            let date = try Date(at, strategy: .iso8601)
            _ = try await stack.api(
                "POST", "/api/purchase-inbox",
                body: [
                    "idempotencyKey": "card:\(UUID().uuidString)", "merchant": merchant, "amount": amount,
                    "currency": currency, "card": card, "capturedAt": Int(date.timeIntervalSince1970 * 1000),
                ], token: token)
        }
        if keepsCapturesLocal {
            try await stack.setFaults([FaultRule(method: "POST", pathPrefix: "/api/purchase-inbox", abort: true)])
        }
    }

    @MainActor
    func purchaseCard(
        _ id: String, freshSeedPerAppearance: Bool = false, note: String? = nil, captures: Bool = true,
        purchases: Bool = true, open: (CardContext) async throws -> Void
    ) async throws {
        try await card(
            id, freshSeedPerAppearance: freshSeedPerAppearance, note: note, today: Self.purchaseToday,
            now: Self.purchaseNow, captures: captures ? Self.espresso : nil,
            prepare: { stack, seed in
                if purchases {
                    try await Self.seedPurchases(stack, seed, keepsCapturesLocal: captures)
                } else {
                    try await stack.setClock(Self.purchaseNow)
                }
            }, open: open)
    }

    /// On iOS 27 Settings › Shortcuts is the MAZ-297 page (`iphone-notification-settings`): the MAZ-291
    /// card is the page on iOS 26, which these simulators don't run. Records it as blocked there.
    @MainActor func shortcutsMovedToNotifications(_ id: String) throws -> Bool {
        guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 else { return false }
        try blocked(
            id,
            note:
                "On iOS 27 Settings › Shortcuts starts with Notifications (iphone-notification-settings, MAZ-297); "
                + "this card is the page on iOS 26 and earlier, which the iOS 27 simulators can't show. Checked on an "
                + "iOS 26 device (docs/ios/qa.md).")
        return true
    }

    static let noReceipts =
        "The test stack has no emailed receipts (the receipt Inbox has no seeds, MAZ-184), so none are listed"
    static let noRates =
        "The test stack doesn't fetch exchange rates, so Steam (US$34.99) shows no home amount until a rate is typed"

    // MARK: iPhone

    @MainActor
    func test_whenSeeded_IphoneInboxCaptured_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-inbox-captured", note: "\(Self.noReceipts). \(Self.noRates).") { card in
            try card.openPurchaseInbox()
            try card.penny.wait(for: Purchases.addAll)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneInboxCapturedEmpty_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-inbox-captured-empty", captures: false, purchases: false) { card in
            try card.openPurchaseInbox()
            try card.penny.wait(for: Inbox.empty, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureAdd_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-add", note: Self.noRates) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Steam")
            try card.penny.wait(for: Purchases.add)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureSplit_ShouldBeCaptured() async throws {
        // MAZ-291 phase 3: Split opens its page; Done there returns to the sheet on the household.
        try await purchaseCard("iphone-capture-split", note: Self.samplePlaces) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Metro")
            try card.penny.tap(Purchases.split)
            let household = card.app.buttons
                .matching(NSPredicate(format: "identifier BEGINSWITH %@", AccessibilityID.Split.household("")))
                .firstMatch
            XCTAssertTrue(household.waitForExistence(timeout: 15))
            household.tap()
            try card.penny.wait(for: AccessibilityID.Split.sharedMode, timeout: 30)
            try card.penny.tap(AccessibilityID.Split.done)
            try card.penny.wait(for: Purchases.splitShare, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureMatch_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "iphone-capture-match", note: "\(Self.noReceipts): only the Coffee entry is offered"
        ) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Mill St. Coffee")
            try card.penny.wait(for: Purchases.addNew)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureAddAll_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-add-all", note: "\(Self.noReceipts). \(Self.noRates).") { card in
            try card.openPurchaseInbox()
            try card.penny.tap(Purchases.addAll)
            try card.penny.wait(for: Purchases.addAllAdd)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureDiscard_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-discard", freshSeedPerAppearance: true) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Metro")
            // Discard needs the server: only captures are kept from it.
            try await card.stack.clearFaults()
            try card.penny.tap(Purchases.discard)
            XCTAssertTrue(card.app.buttons["Undo"].waitForExistence(timeout: 5))
            card.captureNow()
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHomeInboxBadge_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-home-inbox-badge", note: Self.noReceipts) { card in
            try card.penny.openHome()
            try card.penny.wait(for: Inbox.homeRow, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureNudgeSetting_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-nudge-setting", freshSeedPerAppearance: true) { card in
            try card.penny.openSettings()
            try card.penny.reveal(Purchases.nudge, above: card.app.frame.height - 200)
            let row = try card.penny.wait(for: Purchases.nudge)
            // The switch sits at the row's trailing end; a tap that lands while the sheet settles is retried.
            for _ in 0..<3 where !card.penny.element(Purchases.nudgeDetails).exists {
                if row.switches.firstMatch.exists {
                    row.switches.firstMatch.tap()
                } else {
                    row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
                }
                _ = card.penny.acceptSystemAlert("Allow", timeout: 15)
                _ = card.penny.element(Purchases.nudgeDetails).waitForExistence(timeout: 5)
            }
            try card.penny.wait(for: Purchases.nudgeDetails, timeout: 10)
            try card.penny.reveal(Purchases.nudgeDetails, above: card.app.frame.height - 160)
        }
    }

    @MainActor
    func test_whenOnTheLockScreen_IphoneCaptureNudgeNotification_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-capture-nudge-notification",
            note:
                "The Lock Screen is system chrome XCUITest can't show. The reminder's text (\"3 purchases to review\", "
                + "merchants and amounts only when chosen), its 8 PM trigger and that it's scheduled only while "
                + "purchases wait are unit-tested (PurchaseNudgeTests); its look is checked on a device (docs/ios/qa.md)."
        )
    }

    @MainActor
    func test_whenSeeded_IphoneShortcutsSettings_ShouldBeCaptured() async throws {
        if try shortcutsMovedToNotifications("iphone-shortcuts-settings") { return }
        try await purchaseCard("iphone-shortcuts-settings") { card in
            try card.penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
            try card.penny.wait(for: Purchases.seenCard("mastercard7781"), timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneShortcutsCardAdd_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-shortcuts-card-add") { card in
            try card.penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
            try card.penny.tap(Purchases.seenCard("mastercard7781"), timeout: 20)
            try card.penny.tap(Purchases.cardAccount("mc"))
        }
    }

    @MainActor
    func test_whenSeeded_IphoneShortcutsCardEdit_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-shortcuts-card-edit") { card in
            try card.penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
            try card.penny.tap(Purchases.card("visa4412"), timeout: 20)
            try card.penny.wait(for: Purchases.cardRemove)
        }
    }

    @MainActor
    func test_whenSiriAnswers_IphoneSiriAdded_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-siri-added",
            note:
                "Siri and the Shortcuts result card are system UI XCUITest can't drive. The Add expense action's "
                + "save, category and account rules, its words and Undo are unit-tested (PurchaseInboxTests, "
                + "PurchaseNudgeTests); the card is checked on a device (docs/ios/qa.md).")
    }

    @MainActor
    func test_whenSiriAnswers_IphoneSiriRefusals_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-siri-refusals",
            note:
                "Siri is system UI XCUITest can't drive. Each refusal (signed out, demo, locked storage, duplicate, "
                + "zero or negative) and its two lines are unit-tested (PurchaseInboxTests); checked on a device.")
    }

    // MARK: iPad

    @MainActor
    func test_whenSeeded_IpadInboxCaptured_ShouldBeCaptured() async throws {
        try await purchaseCard("ipad-inbox-captured", note: "\(Self.noReceipts). \(Self.noRates).") { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Steam")
            try card.penny.wait(for: Purchases.add, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IpadInboxCapturedEmpty_ShouldBeCaptured() async throws {
        try await purchaseCard("ipad-inbox-captured-empty", captures: false, purchases: false) { card in
            try card.openPurchaseInbox()
            try card.penny.wait(for: Inbox.empty, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IpadShortcutsSettings_ShouldBeCaptured() async throws {
        if try shortcutsMovedToNotifications("ipad-shortcuts-settings") { return }
        try await purchaseCard("ipad-shortcuts-settings") { card in
            try card.penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
            try card.penny.wait(for: Purchases.seenCard("mastercard7781"), timeout: 20)
        }
    }
}

extension CardContext {
    /// The Inbox: Home's row (or Settings › Inbox when nothing waits) on iPhone, the sidebar on iPad.
    @MainActor
    func openPurchaseInbox() throws {
        if Device.isPad {
            try penny.sidebarRow(AccessibilityID.Sidebar.item("inbox")).tap()
        } else if penny.element(Inbox.homeRow).waitForExistence(timeout: 20) {
            penny.element(Inbox.homeRow).tap()
        } else {
            try penny.openSettings()
            try penny.tap(Inbox.settingsRow)
        }
        try penny.wait(for: Inbox.inboxScreen, timeout: 20)
    }

    /// Opens the purchase whose row's label has `merchant` in it.
    @MainActor
    func openPurchase(merchant: String) throws {
        let row = app.buttons
            .matching(
                NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", Purchases.row(""), merchant)
            )
            .firstMatch
        guard row.waitForExistence(timeout: 30) else {
            throw UIExpectationFailed(description: "no purchase row for \(merchant)")
        }
        row.tap()
        if !Device.isPad { try penny.wait(for: Purchases.close) }
    }
}
