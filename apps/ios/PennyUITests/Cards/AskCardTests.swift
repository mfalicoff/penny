import Foundation
import PennyAccessibility
import XCTest

private typealias Ask = AccessibilityID.Ask

/// The Ask Penny cards (MAZ-298), captured with the other cards (`CardCaptureTests`, Cards plan)
/// from the searchable-household scenario as alex. The scenario's clock is Oct 15, so "this month"
/// is October and the newest trip that has started is the Québec weekend: they stand in for the
/// cards' November and Montréal weekend. Typed questions use the Debug stand-in model
/// (`PENNY_TEST_ASK=scripted`), which calls Penny's real tools; the fallback uses `off`.
extension CardCaptureTests {
    @MainActor
    private func openAsk(_ card: CardContext) throws {
        try card.penny.openActivity()
        try card.penny.waitForEntry("p-coffee-2")
        try card.penny.tap(Ask.button)
        try card.penny.wait(for: Ask.suggestion("byCategory"))
    }

    @MainActor
    private func type(_ card: CardContext, _ question: String) throws {
        let field = card.penny.element(AccessibilityID.Activity.search)
        field.tap()
        field.typeText(question + "\n")
    }

    // MARK: iPhone

    @MainActor
    func test_whenSeeded_IphoneAskButton_ShouldBeCaptured() async throws {
        try await card("iphone-ask-button", ask: "scripted") { card in
            try card.penny.openActivity()
            try card.penny.waitForEntry("p-coffee-2")
            try card.penny.wait(for: Ask.button)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskSuggestions_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-suggestions", note: "October and the Québec weekend stand in for November and Montréal",
            ask: "scripted"
        ) { card in try openAsk(card) }
    }

    @MainActor
    func test_whenSeeded_IphoneAskThinking_ShouldBeCaptured() async throws {
        try await card("iphone-ask-thinking", note: "Adding up October", ask: "hold") { card in
            try openAsk(card)
            try type(card, "This month by category")
            try card.penny.wait(for: Ask.working)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskBreakdown_ShouldBeCaptured() async throws {
        try await card("iphone-ask-breakdown", note: "October's spending stands in for November's", ask: "scripted") {
            card in
            try openAsk(card)
            try card.penny.tap(Ask.suggestion("byCategory"))
            try card.penny.wait(for: Ask.breakdown, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskAnswer_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-answer", note: "The Québec weekend (one expense) stands in for the Montréal weekend",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.suggestion("trip"))
            try card.penny.wait(for: Ask.showInActivity, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskCantAnswer_ShouldBeCaptured() async throws {
        try await card("iphone-ask-cant-answer", ask: "scripted") { card in
            try openAsk(card)
            try type(card, "Will I go over budget next month?")
            try card.penny.wait(for: Ask.cannotAnswer, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskEmpty_ShouldBeCaptured() async throws {
        try await card("iphone-ask-empty", note: "Fun in October stands in for Shopping in October", ask: "scripted") {
            card in
            try openAsk(card)
            try type(card, "Fun in October")
            try card.penny.wait(for: Ask.answer, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskUnavailable_ShouldBeCaptured() async throws {
        try await card("iphone-ask-unavailable", ask: "off") { card in
            try openAsk(card)
            try card.penny.wait(for: Ask.unavailable)
        }
    }

    @MainActor
    func test_whenSiriAsks_IphoneAskSiri_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-ask-siri",
            note:
                "Siri's and Shortcuts' snippet is system UI XCUITest can't drive. The Ask Penny action's answers, "
                + "sentences and fallback are unit-tested (AskServiceTests, AskLedgerTests); the snippet is checked "
                + "on a device (docs/ios/qa.md).")
    }

    // MARK: iPhone, open-ended questions

    @MainActor
    func test_whenSeeded_IphoneAskOpenSuggestions_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-open-suggestions", note: "The Québec weekend stands in for Lisbon; October for November",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.wait(for: Ask.open("why"))
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskInvestigating_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-investigating", note: "October against September, and its two categories that moved most",
            ask: "hold"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("why"))
            try card.penny.wait(for: Ask.step(2), timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskReasoned_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-reasoned", note: "October so far against Sep 1–15 stands in for November against Oct 1–9",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("why"))
            try card.penny.wait(for: Ask.checked, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskLong_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-long", note: "The seed's categories and repeating charges stand in for the card's",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("cutBack"))
            try card.penny.wait(for: Ask.checked, timeout: 30)
            // Scrolled to the end, the field still in reach.
            for _ in 0..<4 { card.penny.app.swipeUp() }
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskUnchecked_ShouldBeCaptured() async throws {
        try await card(
            "iphone-ask-unchecked",
            note:
                "The week's largest expense stands in for Taxi Coop; the stand-in model adds a figure Penny can't confirm",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("unusual"))
            try card.penny.wait(for: Ask.leftOut, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneAskOutOfScope_ShouldBeCaptured() async throws {
        try await card("iphone-ask-out-of-scope", ask: "scripted") { card in
            try openAsk(card)
            try type(card, "Should I move my savings into ETFs?")
            try card.penny.wait(for: Ask.outOfScope, timeout: 30)
        }
    }

    @MainActor
    func test_whenSiriAsks_IphoneAskSiriOpen_ShouldBeRecorded() async throws {
        try blocked(
            "iphone-ask-siri-open",
            note:
                "Siri's and Shortcuts' snippet is system UI XCUITest can't drive. The open-ended answer, its "
                + "guardrail and Based on are unit-tested (AskOpenEndedTests, AskGuardrailTests); the snippet and "
                + "Open in Penny are checked on a device (docs/ios/qa.md).")
    }

    // MARK: iPad

    @MainActor
    func test_whenSeeded_IpadAskButton_ShouldBeCaptured() async throws {
        try await card("ipad-ask-button", ask: "scripted") { card in
            try card.penny.openActivity()
            try card.penny.waitForEntry("p-mira")
            try card.penny.tap(AccessibilityID.Row.entry("p-mira"))
            try card.penny.wait(for: Ask.button)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskSuggestions_ShouldBeCaptured() async throws {
        try await card("ipad-ask-suggestions", ask: "scripted") { card in
            try openAsk(card)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskBreakdown_ShouldBeCaptured() async throws {
        try await card("ipad-ask-breakdown", note: "October's spending stands in for November's", ask: "scripted") {
            card in
            try openAsk(card)
            try card.penny.tap(Ask.suggestion("byCategory"))
            try card.penny.wait(for: Ask.breakdown, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskAnswer_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-answer", note: "The Québec weekend's one expense stands in for Dinner at Chez Lou",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.suggestion("trip"))
            try card.penny.wait(for: Ask.showInActivity, timeout: 30)
            try card.penny.tap(AccessibilityID.Row.entry("p-party"))
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskCantAnswer_ShouldBeCaptured() async throws {
        try await card("ipad-ask-cant-answer", ask: "scripted") { card in
            try openAsk(card)
            try type(card, "Will I go over budget next month?")
            try card.penny.wait(for: Ask.cannotAnswer, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskEmpty_ShouldBeCaptured() async throws {
        try await card("ipad-ask-empty", note: "Fun in October stands in for Shopping in October", ask: "scripted") {
            card in
            try openAsk(card)
            try type(card, "Fun in October")
            try card.penny.wait(for: Ask.answer, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskUnavailable_ShouldBeCaptured() async throws {
        try await card("ipad-ask-unavailable", ask: "off") { card in
            try openAsk(card)
            try card.penny.wait(for: Ask.unavailable)
        }
    }

    @MainActor
    func test_whenSiriAsks_IpadAskSiri_ShouldBeRecorded() async throws {
        try blocked(
            "ipad-ask-siri",
            note:
                "Siri's and Shortcuts' snippet is system UI XCUITest can't drive. The Ask Penny action's answers, "
                + "sentences and fallback are unit-tested (AskServiceTests, AskLedgerTests); the snippet is checked "
                + "on a device (docs/ios/qa.md).")
    }

    // MARK: iPad, open-ended questions

    @MainActor
    func test_whenSeeded_IpadAskOpenSuggestions_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-open-suggestions", note: "The Québec weekend stands in for Lisbon; October for November",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.wait(for: Ask.open("why"))
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskInvestigating_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-investigating", note: "October against September, and its two categories that moved most",
            ask: "hold"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("why"))
            try card.penny.wait(for: Ask.step(2), timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskReasoned_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-reasoned", note: "October so far against Sep 1–15 stands in for November against Oct 1–9",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("why"))
            try card.penny.wait(for: Ask.checked, timeout: 30)
            // A category figure under Based on, its entries in the detail column.
            try categoryFigure(card).tap()
            try card.penny.wait(for: Ask.figureDetail)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskLong_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-long", note: "The seed's categories and repeating charges stand in for the card's",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("cutBack"))
            try card.penny.wait(for: Ask.checked, timeout: 30)
            // Scrolled to the end, the field still in reach.
            for _ in 0..<4 { card.penny.app.swipeUp() }
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskUnchecked_ShouldBeCaptured() async throws {
        try await card(
            "ipad-ask-unchecked",
            note:
                "The week's largest expense stands in for Taxi Coop; the stand-in model adds a figure Penny can't confirm",
            ask: "scripted"
        ) { card in
            try openAsk(card)
            try card.penny.tap(Ask.open("unusual"))
            try card.penny.wait(for: Ask.leftOut, timeout: 30)
        }
    }

    @MainActor
    func test_whenSeeded_IpadAskOutOfScope_ShouldBeCaptured() async throws {
        try await card("ipad-ask-out-of-scope", ask: "scripted") { card in
            try openAsk(card)
            try type(card, "Should I move my savings into ETFs?")
            try card.penny.wait(for: Ask.outOfScope, timeout: 30)
        }
    }

    @MainActor
    func test_whenSiriAsks_IpadAskSiriOpen_ShouldBeRecorded() async throws {
        try blocked(
            "ipad-ask-siri-open",
            note:
                "Siri's and Shortcuts' snippet is system UI XCUITest can't drive. The open-ended answer, its "
                + "guardrail and Based on are unit-tested (AskOpenEndedTests, AskGuardrailTests); the snippet and "
                + "Open in Penny are checked on a device (docs/ios/qa.md).")
    }

    /// A category's figure under Based on (not the period's spending).
    @MainActor
    private func categoryFigure(_ card: CardContext) throws -> XCUIElement {
        let figure = card.penny.app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier MATCHES %@", "ask\\.figure\\.total-expense-[a-z].*")).firstMatch
        // Based on may start below the fold.
        if !figure.waitForExistence(timeout: 5) { card.penny.app.swipeUp() }
        guard figure.waitForExistence(timeout: 10) else {
            throw StackError.malformed("no category figure under Based on")
        }
        return figure
    }
}
