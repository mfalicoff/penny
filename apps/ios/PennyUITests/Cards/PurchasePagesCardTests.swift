import Foundation
import PennyAccessibility
import XCTest

private typealias Purchases = AccessibilityID.PurchaseInbox
private typealias Inbox = AccessibilityID.ReceiptInbox

/// The MAZ-291 phase 3 cards: the purchase sheet's Split and "Receipt, repeat, trip" pages, the
/// Done list, quick add, and the system surfaces of the Add expense control and Spotlight. The
/// purchases are `seedPurchases`'s. The scenario's places differ from the cards' sample: Maison
/// (you, Bea and Cam, CAD) stands for Apartment and the Lisbon trip (you and Bea) is in CAD, so
/// names, people and amounts differ; another currency is unit-tested (PurchasePagesRulesTests).
extension CardCaptureTests {
    static let samplePlaces =
        "The scenario's places stand in for the card's: Maison (you, Bea and Cam) for Apartment, and the Lisbon "
        + "trip (you and Bea, in CAD), so the names, people and shares differ"

    /// Metro's purchase sheet, then its Split page.
    @MainActor
    private func openSplitPage(_ card: CardContext) throws {
        try card.openPurchaseInbox()
        try card.openPurchase(merchant: "Metro")
        try card.penny.tap(Purchases.split)
        try card.penny.wait(for: AccessibilityID.Screen.split, timeout: 20)
    }

    /// Chooses the household or trip seeded as `ref` on the Split page and waits for its people.
    @MainActor
    private func choose(_ ref: String, _ card: CardContext) throws {
        guard let id = card.seed?.households[ref] else { throw UIExpectationFailed(description: "no \(ref)") }
        try card.penny.tap(AccessibilityID.Split.household(id), timeout: 20)
        try card.penny.wait(for: AccessibilityID.Split.sharedMode, timeout: 30)
    }

    @MainActor
    private func segment(_ id: String, _ title: String, _ card: CardContext) throws {
        let control = try card.penny.wait(for: id)
        let button = control.buttons[title]
        guard button.waitForExistence(timeout: 10) else { throw UIExpectationFailed(description: "no \(title)") }
        button.tap()
    }

    /// Closes the keyboard, as the person would before looking: a tap on `id`, outside any field (the
    /// pages close it then), and the page back at its top with a tap on the status bar.
    @MainActor
    private func closeKeyboard(_ card: CardContext, tapping id: String) {
        let keyboard = card.app.keyboards.firstMatch
        guard keyboard.exists else { return }
        card.penny.element(id).tap()
        _ = keyboard.waitForNonExistence(timeout: 5)
        card.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.01)).tap()
    }

    @MainActor
    private func type(_ text: String, member alias: String, _ card: CardContext) throws {
        guard let id = card.seed?.userIDs[alias] else { throw UIExpectationFailed(description: "no \(alias)") }
        try card.penny.replaceText(text, in: AccessibilityID.Split.field(id))
    }

    // MARK: iPhone: Split

    @MainActor
    func test_whenSeeded_IphoneCaptureSplitShares_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-split-shares", note: Self.samplePlaces) { card in
            try openSplitPage(card)
            try choose("maison", card)
            try card.penny.wait(for: AccessibilityID.Split.share)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureSplitPersonal_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-split-personal", note: Self.samplePlaces) { card in
            try openSplitPage(card)
            try segment(AccessibilityID.Split.mode, "Equally", card)
            try card.penny.tap(AccessibilityID.Split.peopleIncrement)
            try card.penny.wait(for: AccessibilityID.Split.note)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureSplitAmounts_ShouldBeCaptured() async throws {
        try await purchaseCard("iphone-capture-split-amounts", note: Self.samplePlaces) { card in
            try openSplitPage(card)
            try choose("maison", card)
            try segment(AccessibilityID.Split.sharedMode, "Amounts", card)
            try type("30.00", member: "alex", card)
            try type("20.00", member: "bea", card)
            try card.penny.wait(for: AccessibilityID.Split.leftToAssign)
            closeKeyboard(card, tapping: AccessibilityID.Split.leftToAssign)
            XCTAssertFalse(card.penny.element(AccessibilityID.Split.done).isEnabled)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureSplitPercent_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "iphone-capture-split-percent",
            note: "\(Self.samplePlaces). The Lisbon trip is in CAD, so the footer has no other currency's line"
        ) { card in
            try openSplitPage(card)
            try choose("lisbon", card)
            try segment(AccessibilityID.Split.sharedMode, "Percent", card)
            try type("60", member: "alex", card)
            try type("40", member: "bea", card)
            try card.penny.wait(for: AccessibilityID.Split.share)
            closeKeyboard(card, tapping: AccessibilityID.Split.share)
        }
    }

    // MARK: iPhone: Receipt, repeat, trip

    @MainActor
    func test_whenSeeded_IphoneCaptureDetails_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "iphone-capture-details",
            note: "\(Self.noReceipts), so From Inbox isn't offered. The scenario has no trip of your own: only No trip"
        ) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Metro")
            try card.penny.tap(Purchases.details)
            try card.penny.wait(for: Purchases.detailsRepeat, timeout: 20)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureRepeat_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "iphone-capture-repeat",
            note:
                "No receipt.jpg: the photo picker runs outside Penny and XCUITest can't choose a photo in it. "
                + "Attaching and removing a receipt is covered by the receipt journeys"
        ) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Metro")
            try card.penny.tap(Purchases.details)
            try segment(Purchases.detailsRepeat, "Weekly", card)
            try card.penny.wait(for: Purchases.detailsNext)
            try card.penny.replaceText("Weekly groceries", in: Purchases.detailsNote)
            closeKeyboard(card, tapping: Purchases.detailsNext)
            _ = card.penny.element(Purchases.detailsRepeat).waitForExistence(timeout: 3)
        }
    }

    @MainActor
    func test_whenNoEmailedReceipts_IphoneCaptureReceiptInbox_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-capture-receipt-inbox",
            note:
                "\(Self.noReceipts), so From Inbox isn't offered on the page. The sheet's list, Attach and the "
                + "\"Matches a purchase\" chip use the receipt Inbox's rows; checked with emailed receipts on a device")
    }

    // MARK: iPhone: Done

    /// Done: Metro added to Maison, Steam to your spending, an App Store purchase discarded.
    @MainActor static func seedDone(_ stack: Stack, _ seed: SeedContext?) async throws {
        try await seedPurchases(stack, seed, keepsCapturesLocal: false)
        guard let seed, let maison = seed.households["maison"], let me = seed.userIDs["alex"] else { return }
        let token = try seed.user("alex").token
        let list = try await stack.api("GET", "/api/purchase-inbox?status=to_review", token: token)
        let items = list["items"] as? [[String: Any]] ?? []
        func id(_ merchant: String) -> String? {
            items.first { $0["merchant"] as? String == merchant }?["id"] as? String
        }
        if let metro = id("Metro") {
            let created = try await stack.api(
                "POST", "/api/households/\(maison)/expenses",
                body: [
                    "title": "Metro", "totalCents": 5418, "date": "2026-11-08", "payerUserId": me, "splitMode": "equal",
                    "category": ["name": "Groceries", "icon": "cart-outline", "color": "#E47850"], "note": "",
                    "timezoneOffsetMinutes": 0,
                ], token: token)
            let expense = (created["expense"] as? [String: Any])?["id"] as? String
            _ = try await stack.api(
                "POST", "/api/purchase-inbox/\(metro)/resolve",
                body: ["outcome": "added", "entryId": expense ?? "", "householdId": maison], token: token)
        }
        if let steam = id("Steam") {
            try await stack.updateLedger(token: token) { ledger in
                var transactions = ledger["transactions"] as? [[String: Any]] ?? []
                transactions.append([
                    "id": "c-steam-added", "title": "Steam", "kind": "expense", "total": 4808, "share": 4808,
                    "categoryId": "fun", "date": "2026-11-08", "note": "", "accountId": "amex",
                ])
                ledger["transactions"] = transactions
            }
            _ = try await stack.api(
                "POST", "/api/purchase-inbox/\(steam)/resolve", body: ["outcome": "added", "entryId": "c-steam-added"],
                token: token)
        }
        let appStore = try await stack.api(
            "POST", "/api/purchase-inbox",
            body: [
                "idempotencyKey": "card:\(UUID().uuidString)", "merchant": "App Store", "amount": 139,
                "currency": "CAD",
                "card": "Amex ··1008", "capturedAt": 1_793_000_000_000,
            ], token: token)
        if let discarded = appStore["id"] as? String ?? (appStore["item"] as? [String: Any])?["id"] as? String {
            _ = try await stack.api(
                "POST", "/api/purchase-inbox/\(discarded)/resolve", body: ["outcome": "discarded"], token: token)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneCaptureAdded_ShouldBeCaptured() async throws {
        try await card(
            "iphone-capture-added",
            note:
                "\(Self.samplePlaces). \(Self.noReceipts) and the stack has no trip in another currency, so the "
                + "Mill St. Coffee and TAP rows aren't there; their lines are unit-tested (PurchasePagesTextTests)",
            today: Self.purchaseToday, now: Self.purchaseNow,
            prepare: { stack, seed in try await Self.seedDone(stack, seed) }
        ) { card in
            try card.openPurchaseInbox()
            try segment(Inbox.filter, "Done", card)
            try card.penny.wait(for: Purchases.doneDestination, timeout: 30)
        }
    }

    // MARK: iPhone: the control and Spotlight

    @MainActor
    func test_whenTheControlOpensPenny_IphoneControlQuickAdd_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "iphone-control-quick-add",
            note: "Opened with the control's link (penny:///entries/quick), as the control's action does"
        ) { card in
            try card.penny.openURL("penny:///entries/quick")
            try card.penny.wait(for: AccessibilityID.Screen.addEntry, timeout: 20)
        }
    }

    @MainActor
    func test_whenOnTheSystem_IphoneControlSurfaces_ShouldBeRecorded() async throws {
        let device =
            "is system UI XCUITest can't open or capture. The control (kind com.mfalicoff.penny.AddExpenseControl, "
            + "the penny.add-expense symbol, Add expense) is built in the widget extension; it's checked on a device "
            + "(docs/ios/qa.md)"
        try blocked("iphone-control-center", note: "Control Center \(device)")
        try blocked("iphone-control-lock-screen", note: "The Lock Screen \(device)")
        try blocked("iphone-control-action-button", note: "Settings › Action Button \(device)")
        try blocked(
            "iphone-control-symbol",
            note:
                "The symbol sheet is a design reference, not a screen. The template is PennyWidgets/Assets.xcassets/"
                + "penny.add-expense.symbolset, outlined from docs/design/penny-ios/symbols/penny-add-expense.svg")
        try blocked(
            "iphone-spotlight-add-expense",
            note:
                "Spotlight and Siri's questions are system UI. Add expense is an App Shortcut (plus.circle) that "
                + "asks \"What did you buy?\" and \"How much was it?\" and saves without opening Penny; checked on a device"
        )
        try blocked(
            "iphone-shortcuts-app-tile",
            note: "The Shortcuts app is system UI; its tile and actions come from PennyShortcuts. Checked on a device")
    }

    // MARK: iPad

    @MainActor
    func test_whenSeeded_IpadCaptureSplitShares_ShouldBeCaptured() async throws {
        try await purchaseCard("ipad-capture-split-shares", note: Self.samplePlaces) { card in
            try openSplitPage(card)
            try choose("lisbon", card)
            try segment(AccessibilityID.Split.sharedMode, "Amounts", card)
            try type("30.00", member: "alex", card)
            try type("24.18", member: "bea", card)
            try card.penny.wait(for: AccessibilityID.Split.addsUp)
            closeKeyboard(card, tapping: AccessibilityID.Split.addsUp)
        }
    }

    @MainActor
    func test_whenSeeded_IpadCaptureSplitPersonal_ShouldBeCaptured() async throws {
        try await purchaseCard("ipad-capture-split-personal", note: Self.samplePlaces) { card in
            try openSplitPage(card)
            try segment(AccessibilityID.Split.mode, "Equally", card)
            try card.penny.tap(AccessibilityID.Split.peopleIncrement)
            try card.penny.wait(for: AccessibilityID.Split.note)
        }
    }

    @MainActor
    func test_whenSeeded_IpadCaptureDetails_ShouldBeCaptured() async throws {
        try await purchaseCard(
            "ipad-capture-details", note: "\(Self.noReceipts), so From Inbox isn't listed. No trip of your own"
        ) { card in
            try card.openPurchaseInbox()
            try card.openPurchase(merchant: "Metro")
            try card.penny.tap(Purchases.details)
            try card.penny.wait(for: Purchases.detailsDrop, timeout: 20)
        }
    }
}
