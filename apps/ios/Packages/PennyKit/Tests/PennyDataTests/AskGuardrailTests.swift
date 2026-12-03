import Foundation
import PennyData
import Testing

/// Ask Penny's guardrail (MAZ-298, non-negotiable): every amount and percentage in the model's
/// text must equal a value a tool returned, allowing for the rounding the text writes; numbers
/// inside dates aren't amounts.
struct AskGuardrailTests {
    static let evidence = [
        AskEvidence(.money(1_883_35, currency: "CAD"), figure: "spending"),
        AskEvidence(.money(150_65, currency: "CAD"), figure: "spending"),
        AskEvidence(.percent(8.694_5), figure: "spending"),
        AskEvidence(.money(156_00, currency: "CAD"), figure: "transport"),
        AskEvidence(.money(54_00, currency: "CAD"), figure: "transport"),
        AskEvidence(.money(1_450_00, currency: "CAD"), figure: "home"),
        AskEvidence(.percent(64.87), figure: "groceries"),
        AskEvidence(.money(42_00, currency: "EUR"), figure: "lisbon"),
        AskEvidence(.money(13_700, currency: "JPY"), figure: "tokyo"),
        AskEvidence(.count(17), figure: "transport"),
    ]
    let guardrail = AskGuardrail(evidence: evidence, currency: "CAD", locale: Locale(identifier: "en_CA"))

    func check(_ text: String) -> AskGuardrail.Result { guardrail.check(text) }

    // MARK: Matching numbers

    @Test("whenEveryFigureCameFromATool_Check_ShouldConfirmThemInOrder")
    func matching() {
        let result = check(
            "You've spent $1,883.35 so far in November, $150.65 more than by this point in October (+9%). "
                + "Transport was $156.00 against $54.00.")
        #expect(result.isConfirmed)
        #expect(result.confirmed == ["$1,883.35", "$150.65", "+9%", "$156.00", "$54.00"])
        #expect(result.figureIDs == ["spending", "transport"])
    }

    @Test("whenTheTextHasNoFigures_Check_ShouldConfirmIt")
    func noFigures() {
        #expect(check("Rent didn't change, and everything else is close to usual.").isConfirmed)
        #expect(check("").confirmed.isEmpty)
    }

    @Test("whenSeveralFiguresGaveTheSameNumber_Check_ShouldCreditTheOneTheSentenceNames")
    func sameNumber() {
        let evidence = [
            AskEvidence(.money(40_00, currency: "CAD"), figure: "utilities"),
            AskEvidence(.money(40_00, currency: "CAD"), figure: "gym"),
        ]
        let guardrail = AskGuardrail(
            evidence: evidence, currency: "CAD", locale: Locale(identifier: "en_CA"),
            subjects: ["utilities": "Utilities", "gym": "Gym"])
        #expect(guardrail.check("The gym costs $40.00 a month.").figureIDs == ["gym"])
        #expect(guardrail.check("It costs $40.00 a month.").figureIDs == ["utilities"])
    }

    // MARK: Made-up numbers

    @Test("whenTheModelInventsAnAmount_Check_ShouldRefuseIt")
    func invented() {
        let result = check("You've spent $1,883.35, about $1,900.00 by the end of the week.")
        #expect(!result.isConfirmed)
        #expect(result.confirmed == ["$1,883.35"])
        #expect(result.unconfirmed == ["$1,900.00"])
        #expect(check("You spent $1,883.36.").unconfirmed == ["$1,883.36"])
        #expect(check("Transport went up by $102.00.").unconfirmed == ["$102.00"])
    }

    @Test("whenTheModelComputesARatioOrAPercentage_Check_ShouldRefuseIt")
    func computed() {
        #expect(check("That's 4.4 times your usual ride.").unconfirmed == ["4.4"])
        #expect(check("Home is 77% of it.").unconfirmed == ["77%"])
        #expect(check("About 2,000 dollars.").unconfirmed == ["2,000"])
        #expect(check("You took 18 rides.").unconfirmed == ["18"])
        #expect(check("You took 17 rides.").isConfirmed)
    }

    // MARK: Rounding

    @Test("whenTheTextRoundsAFigure_Check_ShouldAllowTheRoundingItWrites")
    func rounding() {
        #expect(check("You've spent $1,883 so far.").isConfirmed)
        #expect(check("You've spent about $1,883.4 so far.").isConfirmed)
        #expect(check("You've spent $1.9k so far.").isConfirmed)
        #expect(check("You've spent $1,884 so far.").unconfirmed == ["$1,884"])
        #expect(check("You've spent $1,880 so far.").unconfirmed == ["$1,880"])
        #expect(check("Up $151.").isConfirmed)
        #expect(check("Up $150.6.").isConfirmed)
        #expect(check("Up $150.5.").unconfirmed == ["$150.5"])
    }

    // MARK: Percentages

    @Test("whenTheTextWritesAPercentage_Check_ShouldCompareItRoundedAndSignless")
    func percentages() {
        #expect(check("Spending is up 9%.").isConfirmed)
        #expect(check("Spending is up 8.7%.").isConfirmed)
        #expect(check("Spending is up 8.69 %.").isConfirmed)
        #expect(check("Spending is up 9 percent.").isConfirmed)
        #expect(check("Groceries went up 65%, not −65%.").isConfirmed)
        #expect(check("Spending is up 10%.").unconfirmed == ["10%"])
        #expect(check("Spending is up 8%.").unconfirmed == ["8%"])
        // A percentage isn't an amount, and an amount isn't a percentage.
        #expect(check("Up 54%.").unconfirmed == ["54%"])
        #expect(check("Up $9.").unconfirmed == ["$9"])
    }

    // MARK: Currencies

    @Test("whenTheTextNamesACurrency_Check_ShouldMatchOnlyThatCurrencysFigures")
    func currencies() {
        #expect(check("Dinner in Lisbon was €42.00.").isConfirmed)
        #expect(check("Dinner in Lisbon was 42,00 €.").isConfirmed)
        #expect(check("Dinner in Lisbon was EUR 42.").isConfirmed)
        #expect(check("Dinner in Lisbon was $42.00.").unconfirmed == ["$42.00"])
        #expect(check("Transport was €156.00.").unconfirmed == ["€156.00"])
        #expect(check("Transport was CA$156.00, or C$156 or 156.00 CAD.").isConfirmed)
        #expect(check("Transport was US$156.00.").unconfirmed == ["US$156.00"])
        #expect(check("The hotel in Tokyo was ¥13,700.").isConfirmed)
        #expect(check("The hotel in Tokyo was ¥13,701.").unconfirmed == ["¥13,701"])
        // A bare amount with cents is in the home currency.
        #expect(check("Transport was 156.00 this month.").isConfirmed)
        #expect(check("Transport was −$156.00.").confirmed == ["−$156.00"])
    }

    @Test("whenTheLocaleWritesNumbersItsOwnWay_Check_ShouldReadThem")
    func locales() {
        let french = AskGuardrail(evidence: Self.evidence, currency: "CAD", locale: Locale(identifier: "fr_CA"))
        #expect(french.check("Vous avez dépensé 1 883,35 $ jusqu'ici, soit 150,65 $ de plus (+9 %).").isConfirmed)
        #expect(french.check("Vous avez dépensé 1\u{202F}883,35\u{00A0}$.").isConfirmed)
        #expect(french.check("Vous avez dépensé 1 883,36 $.").unconfirmed == ["1 883,36 $"])
        #expect(check("You've spent 1.883,35 €.").unconfirmed == ["1.883,35 €"])
    }

    // MARK: Numbers inside dates

    @Test("whenANumberIsPartOfADate_Check_ShouldLeaveItAlone")
    func dates() {
        #expect(check("From Nov 1–9 you spent $1,883.35.").isConfirmed)
        #expect(check("On Wednesday, Nov 4, you took a ride.").isConfirmed)
        #expect(check("On November 23 and on 4 November.").isConfirmed)
        #expect(check("Between Oct 1 and Oct 9 you spent $54.00.").isConfirmed)
        #expect(check("In 2026 you spent $1,883.35.").isConfirmed)
        #expect(check("On 2026-11-04 at 9:41 you spent $54.00.").isConfirmed)
        #expect(check("Your 3rd ride and the 21st were usual.").isConfirmed)
        #expect(check("Dec 28, 2025–Jan 3, 2026 cost $54.00.").isConfirmed)
        // A month next to an amount doesn't make the amount a date.
        #expect(check("November $1,900.00.").unconfirmed == ["$1,900.00"])
        #expect(check("In November, 1,900.00 went to rent.").unconfirmed == ["1,900.00"])
        // A year written as money is an amount.
        #expect(check("You spent $2026.").unconfirmed == ["$2026"])
    }

    @Test("whenANumberIsASmallCountOrInsideAWord_Check_ShouldLeaveItAlone")
    func smallCounts() {
        #expect(check("I looked at 3 things across 2 trips.").isConfirmed)
        #expect(check("Your B2B and 4x4 rentals.").isConfirmed)
        #expect(check("Top 12 categories.").isConfirmed)
    }

    @Test("whenReadingFigures_Figures_ShouldReturnTheirKindValueAndPrecision")
    func reading() {
        let figures = AskGuardrail.figures(
            in: "Up $1,883.35 (+9%), 1 450,00 € and 17 rides.", locale: Locale(identifier: "en_CA"), currency: "CAD")
        #expect(figures.map(\.text) == ["$1,883.35", "+9%", "1 450,00 €", "17"])
        #expect(figures.map(\.decimals) == [2, 0, 2, 0])
        #expect(figures[0].value == Decimal(string: "1883.35"))
        #expect(figures[1].kind == .percent)
        #expect(figures[2].kind == .money(currencies: ["EUR"]))
        #expect(figures[3].kind == .number)
    }
}
