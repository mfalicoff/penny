import Foundation
import PennyAccessibility
import XCTest

private typealias Purchases = AccessibilityID.PurchaseInbox
private typealias Inbox = AccessibilityID.ReceiptInbox

/// Apple Pay purchases in the Inbox (MAZ-291) against the real .NET API and PostgreSQL. A capture
/// goes through the Capture purchase action's own work (`PENNY_TEST_CAPTURES`, the Shortcuts app
/// itself can't be driven from a UI test), waits on the device while the server can't be reached,
/// uploads once it can, and is triaged with the normal ledger save.
final class PurchaseInboxJourneyTests: PennyUITestCase {
    /// A merchant per run and device, so parallel iPhone and iPad runs never see each other's.
    @MainActor private var bakery: String { "Corner Bakery \(Device.name)" }
    @MainActor private var station: String { "Esso \(Device.name)" }

    /// The account with a Visa account, Visa ··4412 mapped to it, and one purchase already on the
    /// server. Returns the server purchase's id.
    @MainActor private func seedPurchases(_ account: TestAccount) async throws -> String {
        let stack = try await stack()
        try await stack.updateLedger(token: account.token) { ledger in
            var accounts = ledger["accounts"] as? [[String: Any]] ?? []
            accounts.append(["id": "visa", "name": "Visa", "type": "credit"])
            ledger["accounts"] = accounts
        }
        _ = try await stack.api(
            "PUT", "/api/purchase-inbox/cards", body: ["cards": [["card": "Visa ··4412", "accountId": "visa"]]],
            token: account.token)
        let item = try await stack.api(
            "POST", "/api/purchase-inbox",
            body: [
                "idempotencyKey": "ui:\(UUID().uuidString)", "merchant": bakery, "amount": 1250, "currency": "CAD",
                "card": "Visa ··4412", "capturedAt": Self.millis(Stack.defaultNow),
            ], token: account.token)
        return try XCTUnwrap(item["id"] as? String)
    }

    private static func millis(_ iso: String) -> Int {
        let date = (try? Date(iso, strategy: .iso8601)) ?? Date()
        return Int(date.timeIntervalSince1970 * 1000)
    }

    @MainActor private func purchases(_ account: TestAccount, status: String = "to_review") async throws -> [[String:
        Any]]
    {
        let page = try await stack().api("GET", "/api/purchase-inbox?status=\(status)", token: account.token)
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

    /// Offline, a capture stays on the device ("Not synced yet") and uploads once the server answers;
    /// Add saves the expense with the card's account and takes the purchase out of To review; Discard
    /// offers Undo, which puts the purchase back.
    @MainActor
    func test_whenAPurchaseIsCapturedOffline_Inbox_ShouldUploadItAndTriagePurchases() async throws {
        let stack = try await stack()
        let account = try await makeAccount("purchase-inbox")
        let bakeryID = try await seedPurchases(account)
        // Captures can't reach the server: the one the action keeps waits on the device.
        try await stack.setFaults([FaultRule(method: "POST", pathPrefix: "/api/purchase-inbox", abort: true)])
        var options = LaunchOptions()
        options.captures = """
            [{"merchant":"\(station)","amount":"62.30","currency":"CAD","card":"Mastercard ··7781",\
            "at":"2026-10-15T11:00:00Z"}]
            """
        let penny = try await launch(options)
        try penny.signIn(email: account.email, password: account.password)
        try openInbox(penny)
        try penny.wait(for: Purchases.row(bakeryID), timeout: 30)
        let local = penny.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", Purchases.row("local:"))).firstMatch
        XCTAssertTrue(local.waitForExistence(timeout: 30), "the capture waits on the device")
        XCTAssertTrue(penny.app.staticTexts["Not synced yet"].exists)
        XCTAssertTrue(penny.app.staticTexts["No account for this card"].exists)
        screenshot("inbox-capture-not-synced")

        // Back online: the capture uploads and becomes a server purchase.
        try await stack.clearFaults()
        penny.pullToRefresh()
        XCTAssertTrue(local.waitForNonExistence(timeout: 30), "the capture uploaded")
        var waiting: [[String: Any]] = []
        for _ in 0..<30 {
            waiting = try await purchases(account)
            if waiting.count == 2 { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(Set(waiting.compactMap { $0["merchant"] as? String }), [bakery, station])
        let stationID = try XCTUnwrap(waiting.first { $0["merchant"] as? String == station }?["id"] as? String)

        // Add: the expense with the card's account, saved like any entry.
        try penny.tap(Purchases.row(bakeryID))
        try penny.wait(for: Purchases.add)
        XCTAssertEqual(try penny.value(of: Purchases.title), bakery)
        try penny.tap(Purchases.add)
        try penny.waitForAbsence(of: Purchases.row(bakeryID), timeout: 20)
        let ledger = try await stack.waitForLedger(token: account.token, timeout: 30) { ledger in
            LedgerJSON.transaction(ledger, title: bakery) != nil
        }
        let entry = try XCTUnwrap(LedgerJSON.transaction(ledger, title: bakery))
        XCTAssertEqual(entry["total"] as? Int, 1250)
        XCTAssertEqual(entry["accountId"] as? String, "visa")
        let done = try await purchases(account, status: "done")
        XCTAssertEqual(done.first { $0["id"] as? String == bakeryID }?["outcome"] as? String, "added")
        XCTAssertEqual(done.first { $0["id"] as? String == bakeryID }?["entryId"] as? String, entry["id"] as? String)

        // Discard, then Undo from the toast.
        try penny.tap(Purchases.row(stationID))
        try penny.tap(Purchases.discard)
        try penny.waitForAbsence(of: Purchases.row(stationID), timeout: 20)
        let undo = penny.app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3), "the toast offers Undo")
        undo.tap()
        try penny.wait(for: Purchases.row(stationID), timeout: 20)
        let reopened = try await purchases(account)
        XCTAssertEqual(reopened.compactMap { $0["id"] as? String }, [stationID])
    }

    /// Split offers every household and shared trip the person belongs to, and saves the purchase
    /// there as a shared expense on the purchase's day; the purchase leaves To review as added, with
    /// the household's id.
    @MainActor
    func test_whenPurchasesAreSplit_Inbox_ShouldAddThemToASharedTripAndAHousehold() async throws {
        let stack = try await stack()
        let account = try await makeAccount("purchase-split")
        let bakeryID = try await seedPurchases(account)
        let household = try await stack.createHousehold(token: account.token, name: "Maison \(Device.name)")
        let trip = try await stack.api(
            "POST", "/api/households/trips",
            body: [
                "name": "Lisbon \(Device.name)", "currency": "CAD", "startDate": "2026-10-10", "endDate": "2026-10-20",
            ],
            token: account.token)
        let tripID = try XCTUnwrap(
            (trip["household"] as? [String: Any])?["id"] as? String ?? trip["id"] as? String)
        let stationItem = try await stack.api(
            "POST", "/api/purchase-inbox",
            body: [
                "idempotencyKey": "ui:\(UUID().uuidString)", "merchant": station, "amount": 6230, "currency": "CAD",
                "card": "Visa ··4412", "capturedAt": Self.millis(Stack.defaultNow),
            ], token: account.token)
        let stationID = try XCTUnwrap(stationItem["id"] as? String)
        let penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try openInbox(penny)

        for (purchase, target, total) in [(bakeryID, tripID, 1250), (stationID, household, 6230)] {
            try penny.tap(Purchases.row(purchase), timeout: 30)
            try penny.tap(Purchases.split)
            // Both the shared trip and the household are offered.
            try penny.wait(for: AccessibilityID.Split.household(tripID), timeout: 20)
            try penny.wait(for: AccessibilityID.Split.household(household))
            try penny.tap(AccessibilityID.Split.household(target))
            // The Split page (MAZ-291 phase 3): Done returns to the sheet on the household.
            try penny.tap(AccessibilityID.Split.done, timeout: 20)
            try penny.wait(for: Purchases.splitShare, timeout: 20)
            if purchase == bakeryID { screenshot("purchase-split-trip") }
            try penny.tap(Purchases.splitAdd)
            try penny.waitForAbsence(of: Purchases.row(purchase), timeout: 20)
            let expenses = try await stack.expenses(token: account.token, household: target)
            XCTAssertEqual(expenses.count, 1)
            XCTAssertEqual(expenses.first?["totalCents"] as? Int, total)
            XCTAssertEqual(expenses.first?["date"] as? String, Stack.defaultToday)
            let done = try await purchases(account, status: "done").first { $0["id"] as? String == purchase }
            XCTAssertEqual(done?["outcome"] as? String, "added")
            XCTAssertEqual(done?["householdId"] as? String, target)
            XCTAssertEqual(done?["entryId"] as? String, expenses.first?["id"] as? String)
        }
    }

    /// A purchase split into a household in another currency (contract 2.6.0): the shared expense keeps
    /// the amount as paid and its currency, with the purchase day's rate, and its total is in the
    /// household's currency. Needs the stack's synthetic rates (`PENNY_STACK_RATES=1`).
    @MainActor
    func test_whenAPurchaseIsSplitIntoAHouseholdInAnotherCurrency_Inbox_ShouldKeepTheAmountPaidAndTheRate()
        async throws
    {
        let stack = try await stack()
        let account = try await makeAccount("purchase-split-eur")
        let rates = try await stack.api("GET", "/api/rates?base=EUR&date=\(Stack.defaultToday)", token: account.token)
        guard rates["enabled"] as? Bool == true, (rates["rates"] as? [String: Any])?["CAD"] != nil else {
            throw XCTSkip("The stack has no exchange rates: run with PENNY_STACK_RATES=1")
        }
        let bakeryID = try await seedPurchases(account)
        let created = try await stack.api(
            "POST", "/api/households", body: ["name": "Paris \(Device.name)", "currency": "EUR"], token: account.token)
        let household = try XCTUnwrap((created["household"] as? [String: Any])?["id"] as? String)
        let penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try openInbox(penny)
        try penny.tap(Purchases.row(bakeryID), timeout: 30)
        try penny.tap(Purchases.split)
        try penny.tap(AccessibilityID.Split.household(household), timeout: 20)
        try penny.tap(AccessibilityID.Split.done, timeout: 20)
        try penny.wait(for: Purchases.splitShare, timeout: 20)
        screenshot("purchase-split-eur")
        try penny.tap(Purchases.splitAdd)
        try penny.waitForAbsence(of: Purchases.row(bakeryID), timeout: 20)
        let expenses = try await stack.expenses(token: account.token, household: household)
        let expense = try XCTUnwrap(expenses.first)
        XCTAssertEqual(expense["originalCurrency"] as? String, "CAD")
        XCTAssertEqual(expense["originalAmount"] as? Int, 1250)
        XCTAssertNotNil(expense["rate"] as? String)
        let total = try XCTUnwrap(expense["totalCents"] as? Int)
        XCTAssertTrue(total > 0 && total < 1250, "the total is in euros, converted at the day's rate")
        let done = try await purchases(account, status: "done").first { $0["id"] as? String == bakeryID }
        XCTAssertEqual(done?["householdId"] as? String, household)
    }

    /// The purchase sheet's pages (MAZ-291 phase 3): kept personal and "split 3 ways" on the Split
    /// page, then weekly with a note on "Receipt, repeat, trip". Add saves your share of the total,
    /// the head count, the note, and a weekly schedule starting the week after.
    @MainActor
    func test_whenAPurchaseIsSplitThreeWaysAndRepeats_Inbox_ShouldSaveYourShareAndASchedule() async throws {
        let stack = try await stack()
        let account = try await makeAccount("purchase-pages")
        let bakeryID = try await seedPurchases(account)
        let penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try openInbox(penny)
        try penny.tap(Purchases.row(bakeryID), timeout: 30)

        try penny.tap(Purchases.split)
        try penny.wait(for: AccessibilityID.Screen.split, timeout: 20)
        let mode = try penny.wait(for: AccessibilityID.Split.mode)
        mode.buttons["Equally"].tap()
        try penny.tap(AccessibilityID.Split.peopleIncrement)
        XCTAssertTrue(penny.app.staticTexts["$4.17"].waitForExistence(timeout: 5), "a third of $12.50, rounded")
        screenshot("purchase-split-personal")
        try penny.tap(AccessibilityID.Split.done)
        try penny.wait(for: Purchases.add)

        try penny.tap(Purchases.details)
        try penny.wait(for: Purchases.detailsScreen, timeout: 20)
        let repeats = try penny.wait(for: Purchases.detailsRepeat)
        repeats.buttons["Weekly"].tap()
        try penny.wait(for: Purchases.detailsNext)
        try penny.replaceText("Weekly treat", in: Purchases.detailsNote)
        screenshot("purchase-details-weekly")
        try penny.tap(Purchases.detailsDone)

        try penny.tap(Purchases.add)
        try penny.waitForAbsence(of: Purchases.row(bakeryID), timeout: 20)
        let ledger = try await stack.waitForLedger(token: account.token, timeout: 30) { ledger in
            LedgerJSON.transaction(ledger, title: bakery) != nil
        }
        let entry = try XCTUnwrap(LedgerJSON.transaction(ledger, title: bakery))
        XCTAssertEqual(entry["total"] as? Int, 1250)
        XCTAssertEqual(entry["participants"] as? Int, 3)
        XCTAssertLessThan(try XCTUnwrap(entry["share"] as? Int), 1250)
        XCTAssertEqual(entry["note"] as? String, "Weekly treat")
        let rules = ledger["recurring"] as? [[String: Any]] ?? []
        let rule = try XCTUnwrap(rules.first { $0["id"] as? String == entry["recurringId"] as? String })
        XCTAssertEqual(rule["frequency"] as? String, "weekly")
    }

    /// A household purchase split by amounts: Done stays off until the shares add up, and the shared
    /// expense saves the amounts typed.
    @MainActor
    func test_whenAPurchaseIsSplitByAmounts_Inbox_ShouldWaitForSharesThatAddUp() async throws {
        let stack = try await stack()
        let account = try await makeAccount("purchase-amounts")
        let bakeryID = try await seedPurchases(account)
        let household = try await stack.createHousehold(token: account.token, name: "Flat \(Device.name)")
        let penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try openInbox(penny)
        try penny.tap(Purchases.row(bakeryID), timeout: 30)
        try penny.tap(Purchases.split)
        try penny.tap(AccessibilityID.Split.household(household), timeout: 20)
        let mode = try penny.wait(for: AccessibilityID.Split.sharedMode, timeout: 30)
        mode.buttons["Amounts"].tap()
        let field = penny.app.textFields
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", AccessibilityID.Split.field(""))).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        let id = try XCTUnwrap(field.identifier.split(separator: ".").last.map(String.init))
        try penny.replaceText("10.00", in: AccessibilityID.Split.field(id))
        try penny.wait(for: AccessibilityID.Split.leftToAssign)
        XCTAssertFalse(penny.element(AccessibilityID.Split.done).isEnabled, "Done stays off until the shares add up")
        try penny.replaceText("12.50", in: AccessibilityID.Split.field(id))
        try penny.waitForAbsence(of: AccessibilityID.Split.leftToAssign)
        try penny.tap(AccessibilityID.Split.done)
        try penny.tap(Purchases.splitAdd, timeout: 20)
        try penny.waitForAbsence(of: Purchases.row(bakeryID), timeout: 20)
        let expenses = try await stack.expenses(token: account.token, household: household)
        XCTAssertEqual(expenses.first?["totalCents"] as? Int, 1250)
        XCTAssertEqual(expenses.first?["splitMode"] as? String, "exact")
    }

    /// The Wallet Transaction automation's own values (MAZ-291): the Amount as text with its currency
    /// ("CA$18.40", "12,34 €"), an empty merchant and an empty card. Each runs through the Capture
    /// purchase intent's call, saves a draft that uploads and shows in the Inbox, and an amount Penny
    /// can't read saves nothing but is told in Settings › Shortcuts.
    @MainActor
    func test_whenTheWalletAutomationCapturesItsText_Inbox_ShouldShowTheDraftsAndSettingsTheRefusal() async throws {
        let account = try await makeAccount("purchase-automation")
        var options = LaunchOptions()
        options.captures = """
            [{"merchant":"","amount":"CA$18.40","card":"","at":"2026-10-15T11:00:00Z"},\
            {"merchant":"\(station)","amount":"12,34\u{00A0}€","card":"Visa ··4412","at":"2026-10-15T11:05:00Z"},\
            {"merchant":"\(bakery)","amount":"not an amount","card":"Visa ··4412","at":"2026-10-15T11:10:00Z"}]
            """
        let penny = try await launch(options)
        try penny.signIn(email: account.email, password: account.password)

        // Both drafts reach the server; the unreadable one never does.
        var waiting: [[String: Any]] = []
        for _ in 0..<30 {
            waiting = try await purchases(account)
            if waiting.count >= 2 { break }
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertEqual(waiting.count, 2)
        let applePay = try XCTUnwrap(waiting.first { $0["merchant"] as? String == "Apple Pay" })
        XCTAssertEqual(applePay["amount"] as? Int, 1840)
        XCTAssertEqual(applePay["currency"] as? String, "CAD")
        XCTAssertTrue(applePay["card"] == nil || applePay["card"] is NSNull)
        let euro = try XCTUnwrap(waiting.first { $0["merchant"] as? String == station })
        XCTAssertEqual(euro["amount"] as? Int, 1234)
        XCTAssertEqual(euro["currency"] as? String, "EUR")

        try openInbox(penny)
        try penny.wait(for: Purchases.row(try XCTUnwrap(applePay["id"] as? String)), timeout: 30)
        try penny.wait(for: Purchases.row(try XCTUnwrap(euro["id"] as? String)), timeout: 30)
        screenshot("inbox-automation-captures")

        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        let note = try penny.wait(for: Purchases.captureProblem, timeout: 10)
        XCTAssertTrue(
            note.label.contains("Penny couldn't read the purchase's amount."),
            "Settings tells the refusal: \(note.label)")
        // And what the automation gave, so the owner can report the exact text.
        XCTAssertTrue(note.label.contains("Received: «not an amount»"), "Settings shows the text: \(note.label)")
        screenshot("shortcuts-capture-problem")
    }

    /// Settings › Shortcuts: Set up a card seen in a purchase, pick its account and save; the server
    /// holds the mapping. Removing it empties the mapping again.
    @MainActor
    func test_whenACardIsSetUpAndRemoved_Shortcuts_ShouldReplaceTheMappingOnTheServer() async throws {
        let stack = try await stack()
        let account = try await makeAccount("purchase-cards")
        _ = try await seedPurchases(account)
        _ = try await stack.api(
            "POST", "/api/purchase-inbox",
            body: [
                "idempotencyKey": "ui:\(UUID().uuidString)", "merchant": station, "amount": 6230, "currency": "CAD",
                "card": "Mastercard ··7781", "capturedAt": Self.millis(Stack.defaultNow),
            ], token: account.token)
        let penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try penny.wait(for: Purchases.card("visa4412"), timeout: 30)
        try penny.tap(Purchases.seenCard("mastercard7781"), timeout: 30)
        try penny.wait(for: Purchases.cardScreen)
        XCTAssertEqual(try penny.value(of: Purchases.cardName), "Mastercard ··7781")
        try penny.tap(Purchases.cardAccount("visa"))
        try penny.tap(Purchases.cardSave)
        try penny.waitForAbsence(of: Purchases.cardScreen)
        try penny.wait(for: Purchases.card("mastercard7781"))
        var cards = try await stack.api("GET", "/api/purchase-inbox/cards", token: account.token)
        XCTAssertEqual((cards["cards"] as? [[String: Any]])?.count, 2)
        screenshot("shortcuts-two-cards")

        try penny.tap(Purchases.card("mastercard7781"))
        try penny.tap(Purchases.cardRemove)
        try penny.tap(Purchases.cardConfirmRemove)
        try penny.waitForAbsence(of: Purchases.cardScreen)
        cards = try await stack.api("GET", "/api/purchase-inbox/cards", token: account.token)
        XCTAssertEqual((cards["cards"] as? [[String: Any]])?.compactMap { $0["card"] as? String }, ["Visa ··4412"])
    }

    /// Settings › Shortcuts: a default category picked in the category picker shows on the row, after
    /// going back to Settings and after a relaunch, and the picker opens on it.
    @MainActor
    func test_whenADefaultCategoryIsPicked_Shortcuts_ShouldKeepItAfterGoingBackAndRelaunching() async throws {
        let account = try await makeAccount("purchase-default")
        var penny = try await launch()
        try penny.signIn(email: account.email, password: account.password)
        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try penny.tap(Purchases.defaultCategory, timeout: 30)
        try penny.wait(for: AccessibilityID.Screen.categoryPicker)
        try penny.tap(AccessibilityID.EntryForm.pickerCategory("transport"))
        try penny.waitForAbsence(of: AccessibilityID.Screen.categoryPicker)
        try waitForDefaultCategory("Transport", in: penny)

        // Back to Settings, then Shortcuts again.
        try penny.openSettingsPage("appearance", screen: AccessibilityID.Screen.appearance)
        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try waitForDefaultCategory("Transport", in: penny)
        try penny.tap(Purchases.defaultCategory)
        try penny.waitForSelection(AccessibilityID.EntryForm.pickerCategory("transport"))
        try penny.tap(AccessibilityID.EntryForm.pickerClose)
        try penny.waitForAbsence(of: AccessibilityID.Screen.categoryPicker)

        penny = try await relaunch()
        try penny.waitForShell()
        try penny.openSettingsPage("shortcuts", screen: Purchases.shortcutsScreen)
        try waitForDefaultCategory("Transport", in: penny)
        screenshot("shortcuts-default-category")
    }

    @MainActor private func waitForDefaultCategory(_ name: String, in penny: Penny) throws {
        let row = try penny.wait(for: Purchases.defaultCategory, timeout: 30)
        let shows = NSPredicate(format: "label CONTAINS %@", name)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shows, object: row)], timeout: 15)
        XCTAssertEqual(result, .completed, "The default category row shows “\(row.label)”, not \(name)")
    }
}
