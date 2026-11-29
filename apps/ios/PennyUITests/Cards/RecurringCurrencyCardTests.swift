import Foundation
import PennyAccessibility
import XCTest

/// The cards of recurring rules in another currency (MAZ-151, contract 2.8.0), captured with the
/// other cards (`CardCaptureTests`, Cards plan). Like the trip currency cards they need a stack
/// with exchange rates (`PENNY_STACK_RATES=1 ios.sh ui-test cards`: `penny-env --rates`), so the
/// form converts at today's rate. The schedule is made through the app's own form: Music, US$10.99
/// a month.
extension CardCaptureTests {
    @MainActor
    func test_whenSeeded_IphoneScheduleFormCurrency_ShouldBeCaptured() async throws {
        guard try await stack().servesRates() else {
            return try blocked("iphone-schedule-form-currency", note: Self.needsRates)
        }
        try await card(
            "iphone-schedule-form-currency",
            note: "Rates are the stack's synthetic ones, and the first date is the seed's today"
        ) { card in
            try card.fillMusicSchedule()
        }
    }

    @MainActor
    func test_whenSeeded_IphoneRecurringCurrencies_ShouldBeCaptured() async throws {
        guard try await stack().servesRates() else {
            return try blocked("iphone-recurring-currencies", note: Self.needsRates)
        }
        try await card(
            "iphone-recurring-currencies",
            note: "Music is added through the form on the seed's today, so its next date is a month later"
        ) { card in
            // Both appearances share the seed: the light pass adds Music, the dark one finds it.
            try card.penny.openSettingsPage("recurring", screen: AccessibilityID.Screen.recurring)
            let music = card.app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Music")).matching(
                NSPredicate(format: "label CONTAINS %@", "today")
            ).firstMatch
            if !music.waitForExistence(timeout: 5) {
                try card.fillMusicSchedule(fromRecurring: true)
                try card.penny.tap(AccessibilityID.Organize.scheduleSave)
                try card.penny.waitForAbsence(of: AccessibilityID.Screen.scheduleForm)
                guard music.waitForExistence(timeout: 30) else {
                    throw UIExpectationFailed(description: "Music's amount at today's rate did not appear")
                }
            }
            // The saved toast covers the list's end; the card has none.
            try card.penny.waitForAbsence(of: AccessibilityID.Feedback.savedToast, timeout: 10)
        }
    }
}

@MainActor
extension CardContext {
    /// The cards' draft: Recurring › New schedule, US dollars from the currency picker, US$10.99,
    /// named Music, with the keyboard away.
    func fillMusicSchedule(fromRecurring: Bool = false) throws {
        if !fromRecurring { try penny.openSettingsPage("recurring", screen: AccessibilityID.Screen.recurring) }
        try penny.tap(AccessibilityID.Organize.addSchedule, opening: AccessibilityID.Screen.scheduleForm)
        try penny.tap(AccessibilityID.Currencies.scheduleCurrency)
        try penny.wait(for: AccessibilityID.Currencies.Screen.picker)
        let search = app.searchFields.firstMatch
        guard search.waitForExistence(timeout: Penny.timeout) else {
            throw UIExpectationFailed(description: "The currency picker has no search field")
        }
        search.tap()
        search.typeText("US dollar")
        try penny.tap(AccessibilityID.Currencies.option("USD"))
        try penny.waitForAbsence(of: AccessibilityID.Currencies.Screen.picker)
        try penny.type("10.99", into: "scheduleForm.amount")
        // The decimal pad has no Return, so the name goes last and its Return puts the keyboard away.
        try penny.type("Music\n", into: "scheduleForm.title")
        guard app.keyboards.firstMatch.waitForNonExistence(timeout: 3) else {
            throw UIExpectationFailed(description: "Return did not put the keyboard away")
        }
        try penny.wait(for: AccessibilityID.Currencies.scheduleConverted, timeout: 30)
    }
}
