import Foundation
import PennyData
import PennyDomain
import Testing

/// The analyses the model chains for open-ended questions (MAZ-298): same days, trends, repeating
/// charges, trips, households and unusual entries, on the seeded open-ended sample, and the tools
/// that give them to the model with every number kept as evidence.
struct AskInsightsTests {
    let ledger = AskOpenSample.askLedger
    let format = AskOpenSample.format
    static let november = MonthKey(year: 2026, month: 11)!
    static let october = MonthKey(year: 2026, month: 10)!

    // MARK: Same days

    @Test("whenAMonthIsUnderWay_SameDays_ShouldCompareWithTheSameDaysOfTheMonthBefore")
    func sameDays() throws {
        let result = try #require(ledger.sameDays(AskScope(period: .month(Self.november)), with: .month(Self.october)))
        #expect(result.from == AskSample.date("2026-11-01"))
        #expect(result.to == AskSample.date("2026-11-09"))
        #expect(result.previousFrom == AskSample.date("2026-10-01"))
        #expect(result.previousTo == AskSample.date("2026-10-09"))
        #expect(result.total == 1_883_35)
        #expect(result.previousTotal == 1_732_70)
        // The largest increase first: Transport (+$102.00), then Groceries (+$62.47).
        #expect(result.rows.prefix(2).map(\.id) == ["transport", "groceries"])
        #expect(result.rows.first?.amount == 156_00)
        #expect(result.rows.first?.previous == 54_00)
        #expect(result.rows.first { $0.id == "home" }?.previous == 1_450_00)
        // Each side opens the days it counts.
        #expect(result.filters.through == nil || result.filters.through == AskSample.date("2026-11-09"))
        #expect(result.previousFilters.period == .month(Self.october))
        #expect(result.previousFilters.through == AskSample.date("2026-10-09"))
        #expect(result.previousFilters.dateRange.to == AskSample.date("2026-10-09"))
    }

    @Test("whenAMonthHasEnded_SameDays_ShouldCompareTheWholeMonths")
    func wholeMonths() throws {
        let september = MonthKey(year: 2026, month: 9)!
        let result = try #require(ledger.sameDays(AskScope(period: .month(Self.october)), with: .month(september)))
        #expect(result.to == AskSample.date("2026-10-31"))
        #expect(result.previousTo == AskSample.date("2026-09-30"))
        #expect(result.previousFilters.through == nil)
    }

    @Test("whenTheOtherMonthIsShorter_SameDays_ShouldStopAtItsLastDay")
    func shorterMonth() throws {
        let today = AskSample.date("2026-03-31")
        let march = AskLedger(report: AskOpenSample.report, today: today)
        let result = try #require(
            march.sameDays(
                AskScope(period: .month(MonthKey(year: 2026, month: 3)!)),
                with: .month(MonthKey(year: 2026, month: 2)!)))
        #expect(result.previousTo == AskSample.date("2026-02-28"))
        #expect(march.sameDays(AskScope(period: .allTime), with: .month(Self.october)) == nil)
    }

    // MARK: Trends

    @Test("whenAskedForATrend_Trend_ShouldGiveEachMonthOldestFirst")
    func trend() {
        let points = ledger.trend(AskScope(period: .allTime, categoryId: "groceries"), months: 3)
        #expect(points.map(\.month.month) == [9, 10, 11])
        #expect(points.map(\.amount) == [0, 216_30, 158_77])
        #expect(ledger.trend(AskScope(period: .allTime), months: 1).count == 2)
        #expect(ledger.trend(AskScope(period: .allTime), months: 99).count == 24)
    }

    // MARK: Repeating charges

    @Test("whenTheLedgerHasRepeatingCharges_Repeating_ShouldListTheActiveOnesWithTheirMonthlyCost")
    func repeating() {
        let charges = ledger.repeating()
        #expect(charges.map(\.title) == ["Internet", "Transit pass", "Netflix", "Streaming", "Gym"])
        #expect(charges.filter(\.active).reduce(0) { $0 + $1.monthly } == 151_99)
        #expect(charges.first { $0.title == "Netflix" }?.previousShare == 15_49)
        #expect(charges.first { $0.title == "Streaming" }?.householdName == "Apartment")
        #expect(charges.last?.active == false)
        #expect(AskLedger.monthly(12_00, .weekly) == 52_00)
        #expect(AskLedger.monthly(120_00, .yearly) == 10_00)
        #expect(AskLedger.monthly(1_00, .yearly) == 8)
    }

    // MARK: Trips and households

    @Test("whenThereAreTrips_TripTotals_ShouldGiveEachTotalAndCostADay")
    func trips() {
        let trips = ledger.tripTotals()
        #expect(trips.map(\.trip.name) == ["Lisbon", "Montréal weekend"])
        #expect(trips.last?.total == 186_40)
        #expect(trips.last?.days == 3)
        #expect(trips.last?.perDay == 62_13)
        #expect(trips.first?.total == 0)
    }

    @Test("whenInAHousehold_HouseholdTotals_ShouldGiveItsSharedExpensesAtYourShare")
    func households() {
        let totals = ledger.householdTotals(.month(Self.october))
        #expect(totals.map(\.household.name) == ["Apartment"])
        #expect(totals.first?.total == 1_458_00)
        #expect(totals.first?.count == 2)
    }

    // MARK: Unusual entries

    @Test("whenAnExpenseIsFarAboveItsMerchantsUsual_Unusual_ShouldFindIt")
    func unusual() throws {
        let found = ledger.unusual(from: AskSample.date("2026-11-03"), to: AskSample.date("2026-11-09"))
        let taxi = try #require(found.first)
        #expect(found.count == 1)
        #expect(taxi.entry.id == "taxi-nov")
        #expect(taxi.usual == 21_40)
        #expect(taxi.samples == 6)
        #expect(taxi.basis == .merchant(Merchants.key("Taxi Coop")))
        // An ordinary ride is close to usual.
        #expect(ledger.unusual(from: AskSample.date("2026-10-25"), to: AskSample.date("2026-10-25")).isEmpty)
        #expect(AskLedger.median([3, 1, 2]) == 2)
        #expect(AskLedger.median([1, 2]) == 2)
        #expect(AskLedger.median([]) == 0)
    }

    @Test("whenAMerchantHasFewEarlierEntries_Unusual_ShouldCompareWithItsCategory")
    func unusualCategory() {
        var sample = AskOpenSample.ledger
        for (index, day) in ["2026-10-01", "2026-10-03", "2026-10-05", "2026-10-07", "2026-10-09"].enumerated() {
            sample.transactions.append(AskSample.entry("snack-\(index)", "Snack \(index)", "food", 5_00, day))
        }
        sample.transactions.append(AskSample.entry("feast", "Feast", "food", 90_00, "2026-11-08"))
        let ledger = AskLedger(
            report: LedgerReport(ledger: sample, shared: AskOpenSample.shared), today: AskSample.today)
        let found = ledger.unusual(from: AskSample.date("2026-11-08"), to: AskSample.date("2026-11-08"))
        #expect(found.map(\.entry.id) == ["feast"])
        #expect(found.first?.basis == .category("food"))
    }

    // MARK: The tools the model calls

    @Test("whenTheModelComparesTheSameDays_Toolbox_ShouldGivePennysNumbersAndKeepThemAsEvidence")
    func sameDaysTool() {
        var steps: [AskStep] = []
        let toolbox = AskToolbox(ledger: ledger, format: format)
        let output = toolbox.probe(.sameDays(period: .thisMonth))
        #expect(output.contains("Spending, Nov 1–9: $1,883.35"))
        #expect(output.contains("The same days of October, Oct 1–9: $1,732.70"))
        #expect(output.contains("$150.65 more (+9%)"))
        #expect(output.contains("Transport $156.00 against $54.00, $102.00 more (+189%)"))
        #expect(output.contains("Groceries $158.77 against $96.30, $62.47 more (+65%)"))
        steps = toolbox.steps
        #expect(steps.map(\.doing) == ["Comparing November with October"])
        #expect(steps.map(\.done) == ["Compared November with October"])
        let spending = toolbox.figures.first { $0.title == "Spending · Nov 1–9" }
        #expect(spending?.change == "+$150.65 · +9%")
        #expect(spending?.related == toolbox.figures.first { $0.title == "Spending · Oct 1–9" }?.id)
        let transport = toolbox.figures.first { $0.title == "Transport · Nov 1–9" }
        #expect(transport?.detail == "$54.00 on Oct 1–9")
        #expect(transport?.change == "+$102.00")
        #expect(toolbox.figures.first { $0.title == "Groceries · Nov 1–9" }?.change == "+65%")
        #expect(toolbox.evidence.contains(AskEvidence(.money(150_65, currency: "CAD"), figure: spending?.id)))
        _ = toolbox.probe(.sameDays(period: .thisMonth, category: "groceries"))
        #expect(toolbox.steps.last?.doing == "Checking Groceries")
    }

    @Test("whenTheModelCallsEachOpenEndedTool_Toolbox_ShouldDescribeItAndNameTheStep")
    func everyTool() {
        let toolbox = AskToolbox(ledger: ledger, format: format)
        let trend = toolbox.probe(.trend(category: "Groceries", months: 3))
        #expect(trend.contains("November $158.77 (−27% on the month before)"))
        #expect(trend.contains("Average of the 2 full months: $108.15 a month."))
        let repeating = toolbox.probe(.repeating)
        #expect(repeating.contains("4 active repeating charges cost $151.99 a month in all."))
        #expect(repeating.contains("Netflix: $16.99 monthly, was $15.49."))
        #expect(repeating.contains("Gym: $40.00 monthly, paused (costs nothing now)."))
        let trips = toolbox.probe(.trips)
        #expect(trips.contains("Montréal weekend (Oct 3–5, 3 days): $186.40 across 4 expenses, $62.13 a day."))
        #expect(trips.contains("Lisbon (Nov 12–19, 8 days, not started yet)"))
        let households = toolbox.probe(.households(period: .lastMonth))
        #expect(households.contains("Apartment: $1,458.00 across 2 expenses."))
        let unusual = toolbox.probe(.unusual(.thisWeek))
        #expect(
            unusual.contains(
                "Taxi Coop on Wednesday, Nov 4: $94.00. Usual at Taxi Coop: $21.40, the median of the last 6."))
        #expect(
            toolbox.steps.map(\.doing) == [
                "Checking Groceries by month", "Checking repeating charges", "Comparing your trips",
                "Checking households", "Looking for unusual entries",
            ])
        let usual = toolbox.figures.first { $0.title == "Taxi Coop · usual" }
        #expect(usual?.detail == "Median of your last 6 rides")
        #expect(toolbox.figures.first { $0.title == "Taxi Coop · Nov 4" }?.detail == "Transport · Visa")
        #expect(toolbox.figures.first { $0.title == "Repeating charges" }?.destination == .recurring)
        #expect(toolbox.probes.count == 5)
    }

    @Test("whenANameOrPeriodIsUnknown_OpenEndedTools_ShouldSayWhatTheyKnowAndComputeNothing")
    func unknownNames() {
        let toolbox = AskToolbox(ledger: ledger, format: format)
        #expect(toolbox.probe(.sameDays(period: .thisMonth, category: "Pets")).contains("“Groceries”"))
        #expect(toolbox.probe(.sameDays(period: .allTime)).contains("can't be all time"))
        #expect(toolbox.probe(.trend(merchant: "Nowhere")).contains("Frequent merchants"))
        #expect(toolbox.probe(.households(period: .month)).contains("needs a month"))
        #expect(toolbox.figures.isEmpty)
        #expect(toolbox.evidence.isEmpty)
        #expect(toolbox.steps.isEmpty)
    }

    @Test("whenAQuestionStarts_Summary_ShouldBeCompactAndItsNumbersEvidence")
    func summary() {
        let toolbox = AskToolbox(ledger: ledger, format: format)
        let summary = toolbox.summary()
        #expect(summary.contains("Spending Nov 1–9: $1,883.35; Oct 1–9: $1,732.70, $150.65 more (+9%)."))
        #expect(summary.contains("Top categories Nov 1–9: Home $1,450.00, Groceries $158.77, Transport $156.00."))
        #expect(summary.contains("Repeating charges: 4 active, $151.99 a month."))
        #expect(summary.contains("Recent and upcoming trips: Lisbon (Nov 12–19), Montréal weekend (Oct 3–5)."))
        #expect(summary.contains("Households: Apartment."))
        // Never the whole ledger: no single entry.
        #expect(!summary.contains("Taxi Coop"))
        #expect(summary.count < 600)
        #expect(toolbox.steps.isEmpty)
        #expect(!toolbox.evidence.isEmpty)
    }

    @Test("whenAFigureNamesSomeDays_ActivityFilters_ShouldListOnlyThoseDays")
    func through() {
        var filters = ActivityFilters(period: .month(Self.october), through: AskSample.date("2026-10-09"))
        #expect(filters.dateRange.from == AskSample.date("2026-10-01"))
        #expect(filters.dateRange.to == AskSample.date("2026-10-09"))
        #expect(filters.hasAnswerScope)
        let rows = AskOpenSample.report.recorded.filter { filters.admits($0) && $0.kind == .expense }
        #expect(rows.reduce(0) { $0 + $1.share } == 1_732_70)
        filters.period = .month(Self.november)
        #expect(filters.through == nil)
        #expect(ActivityFilters(period: .month(Self.november), through: AskSample.date("2026-10-09")).through == nil)
        var cleared = ActivityFilters(period: .month(Self.october), through: AskSample.date("2026-10-09"))
        cleared.clearNarrowing()
        #expect(cleared.through == nil)
    }
}
