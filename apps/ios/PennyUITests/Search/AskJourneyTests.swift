import PennyAccessibility
import XCTest

private typealias Ask = AccessibilityID.Ask

/// Ask Penny (MAZ-298) on Activity's search field, against the real API: the Ask button switches
/// the field to Ask and back, a suggested question is answered from Penny's own query (no model),
/// and Show in Activity opens the answer's filters so the list adds up to it. Typed questions use
/// the Debug stand-in model (`PENNY_TEST_ASK=scripted`): the simulator's model can't be scripted,
/// and the model's wording is never tested.
final class AskJourneyTests: PennyUITestCase {
    /// Two expenses this month, in two categories.
    @MainActor
    private func seed(_ stack: Stack, _ account: TestAccount) async throws -> (food: String, groceries: String) {
        let food = "ask-food-\(stack.configuration.runID)-\(Device.name)"
        let groceries = "ask-groceries-\(stack.configuration.runID)-\(Device.name)"
        try await stack.addTransactions(
            token: account.token,
            [
                Stack.Transaction(id: food, title: "Corner café", cents: 875, categoryID: "food"),
                Stack.Transaction(id: groceries, title: "Market run", cents: 1999, categoryID: "groceries"),
            ])
        return (food, groceries)
    }

    @MainActor
    private func activity(_ account: TestAccount, waitingFor id: String, ask: String) async throws -> Penny {
        var options = LaunchOptions()
        options.ask = ask
        let penny = try await launch(options)
        try penny.signIn(email: account.email, password: account.password)
        try penny.openActivity()
        try penny.waitForEntry(id)
        return penny
    }

    /// Without the model: the Ask button turns Ask on with the suggested questions and the note;
    /// "This month by category" answers with Penny's total; Show in Activity turns Ask off and
    /// lists the month's expenses; typing with Ask on searches instead.
    @MainActor
    func test_whenASuggestedQuestionIsPicked_Ask_ShouldAnswerAndShowItInActivity() async throws {
        let stack = try await stack()
        let account = try await makeAccount("ask-suggested")
        let ids = try await seed(stack, account)
        let penny = try await activity(account, waitingFor: ids.food, ask: "off")

        let button = try penny.wait(for: Ask.button)
        XCTAssertEqual(button.value as? String, "Off")
        button.tap()
        try penny.wait(for: Ask.unavailable)
        try penny.wait(for: Ask.suggestion("byCategory"))
        XCTAssertEqual(penny.element(Ask.button).value as? String, "On")
        XCTAssertFalse(penny.element(AccessibilityID.Row.entry(ids.food)).exists, "the list stayed under Ask")
        screenshot("ask-suggestions")

        try penny.tap(Ask.suggestion("byCategory"))
        let total = try penny.wait(for: Ask.total, timeout: 30)
        XCTAssertTrue(total.label.contains("28.74"), total.label)
        try penny.wait(for: Ask.row("food"))
        try penny.wait(for: Ask.row("groceries"))
        screenshot("ask-answer")

        try penny.tap(Ask.showInActivity)
        try penny.wait(for: AccessibilityID.Row.entry(ids.food))
        try penny.wait(for: AccessibilityID.Row.entry(ids.groceries))
        XCTAssertEqual(penny.element(Ask.button).value as? String, "Off")
        XCTAssertFalse(penny.element(Ask.total).exists)
        screenshot("ask-show-in-activity")

        // Without the model, typing turns Ask off and searches the words.
        try penny.tap(Ask.button)
        try penny.wait(for: Ask.suggestion("byCategory"))
        let field = penny.element(AccessibilityID.Activity.search)
        field.tap()
        field.typeText("Market")
        XCTAssertEqual(penny.element(Ask.button).value as? String, "Off")
        try penny.wait(for: AccessibilityID.Row.entry(ids.groceries), timeout: 30)
    }

    /// With the (stand-in) model: a question no query can answer says so, and Search for its
    /// words turns Ask off and searches them.
    @MainActor
    func test_whenAQuestionCantBeAnswered_Ask_ShouldOfferToSearchItsWords() async throws {
        let stack = try await stack()
        let account = try await makeAccount("ask-cant")
        let ids = try await seed(stack, account)
        let penny = try await activity(account, waitingFor: ids.food, ask: "scripted")

        try penny.tap(Ask.button)
        try penny.wait(for: Ask.suggestion("byCategory"))
        XCTAssertFalse(penny.element(Ask.unavailable).exists)
        let field = penny.element(AccessibilityID.Activity.search)
        field.tap()
        field.typeText("Will I go over budget next month?\n")
        try penny.wait(for: Ask.cannotAnswer, timeout: 30)
        screenshot("ask-cannot-answer")

        try penny.tap(Ask.searchWords)
        XCTAssertEqual(penny.element(Ask.button).value as? String, "Off")
        XCTAssertEqual(penny.element(AccessibilityID.Activity.search).value as? String, "budget")
    }
}
