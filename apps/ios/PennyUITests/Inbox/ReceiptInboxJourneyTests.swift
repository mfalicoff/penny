import Foundation
import PennyAccessibility
import XCTest

private typealias Inbox = AccessibilityID.ReceiptInbox
private typealias IDs = AccessibilityID.Households

/// Emailed receipts attached to a shared household expense (MAZ-301), against the real API,
/// PostgreSQL, penny-render and the Email Worker (`PENNY_STACK_EMAIL=1`; skipped without it). The
/// email is synthetic and reaches the inbox the way Cloudflare Email Routing would deliver it.
final class ReceiptInboxJourneyTests: PennyUITestCase {
    private static let attachment = "Fwd_ Confirmation of the order #1042.pdf"

    /// A one-page PDF whose bytes pass the receipt signature check (as in the full-stack email test).
    private static let pdf = Data(
        ("%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj 2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj "
            + "3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 612 792]>>endobj\ntrailer<</Root 1 0 R>>\n%%EOF\n").utf8)

    private struct Arranged {
        let alex: TestAccount
        let bea: TestAccount
        let household: String
        let expense: String
        let item: String
        let receiptID: String
    }

    /// Alex and Bea share a household; Alex paid "Pizza night" on the day an order email reaches
    /// Alex's receipt address, so it is the attach sheet's suggestion.
    /// Runs on real time (see `arrange`), so the app is launched without a pinned day.
    @MainActor private func arrange() async throws -> Arranged {
        let stack = try await stack()
        _ = try stack.emailWorker()
        // The Email Worker signs each delivery with the real time, which the API checks against its
        // clock: these journeys run on real time, not the pinned test day.
        try await stack.unpinClock()
        let alex = try await makeAccount("receipt-inbox-alex")
        let bea = try await makeAccount("receipt-inbox-bea")
        let household = try await stack.createHousehold(token: alex.token, name: "Flat \(Device.name)")
        try await stack.join(token: bea.token, code: try await stack.invite(token: alex.token, household: household))

        let address = try await stack.createReceiptAddress(token: alex.token)
        try await stack.mailReceipt(
            to: address, subject: "Order 1042 confirmed", attachment: Self.attachment, pdf: Self.pdf)
        let items = try await stack.waitForReceiptInbox(token: alex.token) { !$0.isEmpty }
        let item = items[0]
        let files = item["files"] as? [[String: Any]] ?? []
        let file = try XCTUnwrap(files.first { $0["kind"] as? String == "attachment" }, "the PDF is in the inbox")
        let received = (item["receivedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } ?? .now
        let day = received.formatted(.iso8601.year().month().day())
        let expense = try await stack.createExpense(
            token: alex.token, household: household, payer: alex.userID, title: "Pizza night", cents: 6749, date: day)
        return Arranged(
            alex: alex, bea: bea, household: household, expense: expense,
            item: try XCTUnwrap(item["id"] as? String), receiptID: try XCTUnwrap(file["receiptId"] as? String))
    }

    @MainActor private var realTime: LaunchOptions {
        var options = LaunchOptions()
        options.today = nil
        options.now = nil
        return options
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

    @MainActor private func openExpense(_ penny: Penny, _ arranged: Arranged) throws {
        try penny.openHousehold(arranged.household)
        try penny.showHouseholdSection("Expenses")
        try penny.waitAfterRefresh(for: IDs.expense(arranged.expense))
        try penny.tap(IDs.expense(arranged.expense))
        // The wide iPad page selects the expense beside the list; its page opens from there.
        if Device.isPad, !penny.element(AccessibilityID.Screen.householdExpense).waitForExistence(timeout: 5) {
            try penny.tap(IDs.selectedExpenseOpen)
        }
        try penny.wait(for: AccessibilityID.Screen.householdExpense)
    }

    /// The detail keeps every section under the receipt: both shares, Edit and Delete for
    /// everyone, and Changes.
    @MainActor private func expectWholeDetail(_ penny: Penny, _ arranged: Arranged) throws {
        try penny.wait(for: IDs.expenseShare, timeout: 20)
        // The Receipt row keeps a row's height: a long file name once made it hundreds of points tall.
        let receipt = try penny.wait(for: IDs.expenseReceipt)
        XCTAssertLessThan(receipt.frame.height, 120, "the Receipt row is one row, not the rest of the page")
        try penny.wait(for: IDs.share(arranged.alex.userID))
        try penny.wait(for: IDs.share(arranged.bea.userID))
        let list = penny.app.collectionViews.matching(identifier: AccessibilityID.Screen.householdExpense).firstMatch
        let history = penny.element(IDs.expenseHistory)
        for _ in 0..<4 where !(history.exists && history.isHittable) {
            (list.exists ? list : penny.app.collectionViews.firstMatch).swipeUp()
        }
        try penny.wait(for: IDs.markPaid(arranged.bea.userID))
        try penny.wait(for: IDs.expenseEdit)
        try penny.wait(for: IDs.expenseDelete)
        try penny.wait(for: IDs.expenseHistory)
    }

    @MainActor private func expectAttached(_ arranged: Arranged) async throws {
        let stack = try await stack()
        let expense = try await stack.expenses(token: arranged.bea.token, household: arranged.household)
            .first { $0["id"] as? String == arranged.expense }
        XCTAssertEqual(expense?["receiptId"] as? String, arranged.receiptID, "the PDF is the expense's receipt")
        let left = try await stack.receiptInbox(token: arranged.alex.token)
        let item = left.first { $0["id"] as? String == arranged.item }
        let linked = (item?["files"] as? [[String: Any]] ?? []).first {
            $0["receiptId"] as? String == arranged.receiptID
        }
        XCTAssertTrue(item == nil || linked?["linked"] as? Bool == true, "the inbox knows the PDF is attached")
    }

    /// Inbox › the email › Attach to… › the suggested shared expense › Attach: the confirm step
    /// opens (it was a blank page), the PDF is attached, and the expense keeps every section.
    @MainActor
    func test_whenAnEmailedReceiptIsAttachedFromTheInbox_SharedExpense_ShouldGetItAndKeepItsDetail() async throws {
        let arranged = try await arrange()
        let penny = try await launch(realTime)
        try penny.signIn(email: arranged.alex.email, password: arranged.alex.password)

        try openInbox(penny)
        try penny.tap(Inbox.item(arranged.item), timeout: 30)
        try penny.wait(for: Inbox.itemScreen)
        try penny.tap(Inbox.attach)
        try penny.wait(for: Inbox.attachScreen)
        // The rendered email and the PDF: choose the PDF, then the expense.
        if penny.element(Inbox.attachFile(arranged.receiptID)).waitForExistence(timeout: 5) {
            try penny.tap(Inbox.attachFile(arranged.receiptID))
            try penny.tap(Inbox.attachNext)
        }
        try penny.tap(Inbox.target("shared-\(arranged.expense)"), timeout: 30)
        try penny.wait(for: Inbox.preview)
        try penny.wait(for: Inbox.sharedNote)
        screenshot("receipt-attach-confirm")
        try penny.tap(Inbox.confirm)
        try penny.waitForAbsence(of: Inbox.attachScreen, timeout: 30)
        try await expectAttached(arranged)

        try openExpense(penny, arranged)
        try expectWholeDetail(penny, arranged)
        screenshot("shared-expense-with-emailed-receipt")
    }

    /// The shared expense › Edit › Receipt, note › From inbox › the PDF › Save: the detail keeps
    /// Shares, Edit and Delete for everyone, and Changes under the new Receipt row.
    @MainActor
    func test_whenAnEmailedReceiptIsPickedInTheSharedForm_Detail_ShouldKeepEverySection() async throws {
        let arranged = try await arrange()
        let penny = try await launch(realTime)
        try penny.signIn(email: arranged.alex.email, password: arranged.alex.password)

        try openExpense(penny, arranged)
        try penny.tap(IDs.expenseEdit)
        try penny.wait(for: IDs.Screen.expenseForm)
        try penny.tap(IDs.formDetails)
        try penny.tap(Inbox.fromInbox)
        try penny.wait(for: Inbox.pickerScreen)
        try penny.tap(Inbox.file(arranged.receiptID), timeout: 30)
        try penny.waitForAbsence(of: Inbox.pickerScreen)
        try penny.wait(for: AccessibilityID.Receipt.attached)
        penny.app.navigationBars.buttons.element(boundBy: 0).tap()
        try penny.tap(IDs.formSave)
        try penny.waitForAbsence(of: IDs.Screen.expenseForm, timeout: 20)
        try await expectAttached(arranged)

        try expectWholeDetail(penny, arranged)
        screenshot("shared-expense-after-from-inbox")
    }
}
