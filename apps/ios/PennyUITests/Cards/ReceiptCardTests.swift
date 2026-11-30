import Foundation
import PennyAccessibility
import XCTest

private typealias Receipt = AccessibilityID.HouseholdReceipt

/// The household and trip receipt cards (MAZ-296), captured with the other cards
/// (`CardCaptureTests`, Cards plan) from the searchable-household scenario: Maison (Alex, Béa; Cam
/// left) stands in for Apartment, and the Lisbon trip for Lisbon. The scenario's clock is Oct 15,
/// so the receipt opens on October; the empty month is November (`today` Nov 9), which has no
/// shared expenses.
extension CardCaptureTests {
    static let emptyMonthToday = "2026-11-09"

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceiptButton_ShouldBeCaptured() async throws {
        try await card("iphone-household-receipt-button") { card in
            try card.penny.openHousehold(card.seeded().household("maison"))
            try card.penny.wait(for: Receipt.button)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneTripReceiptButton_ShouldBeCaptured() async throws {
        try await card("iphone-trip-receipt-button") { card in
            try card.penny.openLisbon(card.seeded())
            try card.penny.wait(for: Receipt.button)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceipt_ShouldBeCaptured() async throws {
        try await card("iphone-household-receipt", note: "Maison's October stands in for Apartment's November") {
            card in try card.openReceipt(household: true)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceiptEnd_ShouldBeCaptured() async throws {
        try await card("iphone-household-receipt-end") { card in
            try card.openReceipt(household: true)
            let paper = try card.penny.wait(for: Receipt.paper)
            for _ in 0..<4 { paper.swipeUp(velocity: .fast) }
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceiptSubtotals_ShouldBeCaptured() async throws {
        try await card("iphone-household-receipt-subtotals") { card in
            try card.openReceipt(household: true)
            try card.penny.selectSegment("Subtotals", in: Receipt.slip)
            try card.penny.wait(for: Receipt.subtotalsPage)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceiptMonths_ShouldBeCaptured() async throws {
        try await card(
            "iphone-household-receipt-months",
            note: "Maison started in September 2026, so the menu lists October and September"
        ) { card in
            try card.openReceipt(household: true)
            try card.penny.tap(Receipt.month)
            _ = card.app.buttons["September 2026"].waitForExistence(timeout: Penny.timeout)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneHouseholdReceiptEmpty_ShouldBeCaptured() async throws {
        try await card("iphone-household-receipt-empty", today: Self.emptyMonthToday) { card in
            try card.openReceipt(household: true)
            try card.penny.wait(for: Receipt.empty)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneTripReceipt_ShouldBeCaptured() async throws {
        try await card("iphone-trip-receipt", note: "The seed's Lisbon trip is in CAD only") { card in
            try card.openReceipt(household: false)
        }
    }

    @MainActor
    func test_whenSeeded_IphoneReceiptPrinting_ShouldBeRecorded() async throws {
        guard !Device.isPad else { throw XCTSkip("iphone-receipt-printing is recorded on the iPhone run") }
        try blocked(
            "iphone-receipt-printing",
            note:
                "Captures run with animation off (MAZ-287), so the feed can't be caught halfway; the motion is "
                + "covered by docs/design/motion.md and a device check")
    }

    @MainActor
    func test_whenSeeded_IphoneReceiptShareSheet_ShouldBeCaptured() async throws {
        try await card("iphone-receipt-share-sheet") { card in
            try card.openReceipt(household: true)
            try card.penny.tap(Receipt.share)
            _ = card.app.otherElements["ActivityListView"].waitForExistence(timeout: Penny.timeout)
            sleep(1)
        }
    }

    @MainActor
    func test_whenSeeded_IpadHouseholdReceiptButton_ShouldBeCaptured() async throws {
        try await card("ipad-household-receipt-button") { card in
            try card.penny.openHousehold(card.seeded().household("maison"))
            try card.penny.wait(for: Receipt.button)
        }
    }

    @MainActor
    func test_whenSeeded_IpadTripReceiptButton_ShouldBeCaptured() async throws {
        try await card("ipad-trip-receipt-button") { card in
            try card.penny.openLisbon(card.seeded())
            try card.penny.wait(for: Receipt.button)
        }
    }

    @MainActor
    func test_whenSeeded_IpadHouseholdReceipt_ShouldBeCaptured() async throws {
        try await card("ipad-household-receipt") { card in try card.openReceipt(household: true) }
    }

    @MainActor
    func test_whenSeeded_IpadTripReceipt_ShouldBeCaptured() async throws {
        try await card("ipad-trip-receipt") { card in
            try card.openReceipt(household: false)
            try card.penny.selectSegment("Subtotals", in: Receipt.slip)
            try card.penny.turnOn(Receipt.subtotalsPage)
        }
    }
}

extension CardContext {
    /// Opens Maison (or the Lisbon trip) and its receipt, printed.
    @MainActor
    func openReceipt(household: Bool) throws {
        if household {
            try penny.openHousehold(seeded().household("maison"))
        } else {
            try penny.openLisbon(seeded())
        }
        try penny.tap(Receipt.button, opening: Receipt.screen)
        _ = app.descendants(matching: .any)[Receipt.paper].waitForExistence(timeout: 20)
    }
}
