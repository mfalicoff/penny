import Foundation
import PennyData
import PennyDomain
import Testing

/// Ask Penny's query layer (MAZ-298) on the seeded sample ledger (`AskSample`): every amount is
/// Penny's, your share in the home currency, with the shared rent at Max's share.
struct AskLedgerTests {
    let ask = AskSample.askLedger
    let november = ActivityFilters.Period.month(MonthKey(year: 2026, month: 11)!)
    let october = ActivityFilters.Period.month(MonthKey(year: 2026, month: 10)!)

    @Test("whenAskingThisMonthByCategory_Total_ShouldMatchInsightsWithTheSharedRentAtYourShare")
    func monthByCategory() {
        let answer = ask.answer(.total(AskScope(period: november)))
        #expect(answer.total == 1_883_35)
        #expect(answer.count == 9)
        #expect(
            answer.rows.map(\.name) == ["Home", "Groceries", "Transport", "Food & drinks", "Shopping", "Entertainment"])
        #expect(answer.rows.map(\.amount) == [1_450_00, 158_77, 156_00, 80_60, 24_99, 12_99])
        #expect(answer.rows.first?.percent == 77)
        #expect(answer.from == AskSample.date("2026-11-01") && answer.to == AskSample.today)
        // The same number as Home's recorded spending for the month.
        #expect(
            answer.total
                == AskSample.report.month(MonthKey(year: 2026, month: 11)!, today: AskSample.today).recorded.expense)
        #expect(answer.filters == ActivityFilters(period: november, kind: .expense))
    }

    @Test("whenAskingForOneCategory_Total_ShouldHighlightItAmongTheMonthsCategories")
    func oneCategory() {
        let answer = ask.answer(.total(AskScope(period: november, categoryId: "food")))
        #expect(answer.total == 80_60)
        #expect(answer.count == 2)
        #expect(answer.highlightedRowID == "food")
        #expect(answer.rows.count == 6)
        #expect(answer.filters.categoryId == "food")
    }

    @Test("whenAskingForATrip_Total_ShouldListItsExpensesNewestFirstWhateverThePeriod")
    func trip() {
        let answer = ask.answer(.total(AskScope(period: november, tripId: "montreal")))
        #expect(answer.total == 186_40)
        #expect(answer.count == 4)
        #expect(answer.rows.isEmpty)
        #expect(answer.entries.map(\.id) == ["bagels", "chez-lou", "museum", "train"])
        #expect(answer.from == AskSample.date("2026-10-03") && answer.to == AskSample.date("2026-10-05"))
        #expect(answer.filters == ActivityFilters(period: .allTime, kind: .expense, tripId: "montreal"))
        // The trip page's own total.
        #expect(answer.total == AskSample.report.trip(AskSample.ledger.trips[0]).total)
    }

    @Test("whenAskingForAHousehold_Total_ShouldCountOnlyItsSharedExpensesAtYourShare")
    func household() {
        let answer = ask.answer(.total(AskScope(period: .year(2026), householdId: "apartment")))
        #expect(answer.total == 2_900_00)
        #expect(answer.count == 2)
        #expect(answer.entries.allSatisfy { $0.householdName == "Apartment" })
        #expect(ask.household(named: "apartment")?.id == "apartment")
    }

    @Test("whenAskingForAnAccountOrAMerchant_Total_ShouldNarrowToIt")
    func accountAndMerchant() {
        let chequing = ask.answer(.total(AskScope(period: november, accountId: "chequing")))
        #expect(chequing.total == 158_77)
        let metro = ask.answer(.total(AskScope(period: .allTime, merchant: "metro")))
        #expect(metro.total == 229_87)
        #expect(metro.entries.map(\.id) == ["metro-1", "metro-oct"])
    }

    @Test("whenAskingForTopMerchantsOrCategories_Top_ShouldRankThemLargestFirst")
    func top() {
        let merchants = ask.answer(.top(.merchant, AskScope(period: november), limit: 3))
        #expect(merchants.rows.map(\.name) == ["Rent", "Metro", "Uber"])
        #expect(merchants.rows.map(\.amount) == [1_450_00, 109_87, 94_00])
        #expect(merchants.total == 1_883_35)
        let categories = ask.answer(.top(.category, AskScope(period: october), limit: 2))
        #expect(categories.rows.map(\.name) == ["Home", "Groceries"])
    }

    @Test("whenAskingForTheBiggestExpense_Top_ShouldReturnTheLargestEntry")
    func biggest() {
        let answer = ask.answer(.top(.entry, AskScope(period: .year(2026)), limit: 5))
        #expect(answer.total == 1_899_00)
        #expect(answer.entries.first?.title == "Laptop")
        #expect(answer.entries.count == 5)
        #expect(answer.entries.map(\.share) == answer.entries.map(\.share).sorted(by: >))
    }

    @Test("whenComparingTwoMonths_Compare_ShouldGiveBothTotalsAndEachCategorysChange")
    func compare() {
        let answer = ask.answer(.compare(AskScope(period: november), with: october))
        #expect(answer.total == 1_883_35)
        #expect(answer.previousTotal == 1_756_40)
        #expect(answer.previousPeriod == october)
        let food = answer.rows.first { $0.id == "food" }
        #expect(food?.amount == 80_60 && food?.previous == 86_40)
    }

    @Test("whenThePeriodHasNothing_Answer_ShouldBeAnEmptyAnswerNotAnError")
    func empty() {
        let answer = ask.answer(.total(AskScope(period: october, categoryId: "shopping")))
        #expect(answer.isEmpty)
        #expect(answer.total == 0)
        #expect(answer.from == AskSample.date("2026-10-01") && answer.to == AskSample.date("2026-10-31"))
    }

    @Test("whenListingEntries_List_ShouldGiveTheNewestFirstAndTheWholeTotal")
    func list() {
        let answer = ask.answer(.list(AskScope(period: november, categoryId: "groceries"), limit: 1))
        #expect(answer.entries.map(\.id) == ["groceries-1"])
        #expect(answer.total == 158_77)
        #expect(answer.count == 2)
    }

    @Test("whenAskingAboutIncome_Total_ShouldLeaveOutIncomeDatedAfterToday")
    func income() {
        let answer = ask.answer(.total(AskScope(period: november, kind: .income)))
        #expect(answer.total == 3_200_00)
        #expect(answer.count == 1)
    }

    @Test("whenAQuestionNamesThingsLoosely_Names_ShouldResolveToTheLedgers")
    func names() {
        #expect(ask.category(named: "food")?.id == "food")
        #expect(ask.category(named: "FOOD & DRINKS")?.id == "food")
        #expect(ask.category(named: "groc")?.id == "groceries")
        #expect(ask.category(named: "salary", kind: .expense)?.id == "salary")
        #expect(ask.category(named: "rent") == nil)
        #expect(ask.trip(named: "montreal")?.id == "montreal")
        #expect(ask.account(named: "visa")?.id == "visa")
        #expect(ask.merchant(named: "chez lou")?.name == "Dinner at Chez Lou")
        #expect(ask.merchant(named: "Costco") == nil)
        #expect(ask.latestTrip?.id == "montreal")
    }

    @Test("whenAQuestionNamesAPeriod_Period_ShouldBeRelativeToToday")
    func periods() {
        #expect(ask.period(.thisMonth) == november)
        #expect(ask.period(.lastMonth) == october)
        #expect(ask.period(.month, month: 10) == october)
        #expect(ask.period(.month, month: 12) == .month(MonthKey(year: 2025, month: 12)!))
        #expect(ask.period(.month, month: 3, year: 2024) == .month(MonthKey(year: 2024, month: 3)!))
        #expect(ask.period(.month) == nil)
        #expect(ask.period(.lastYear) == .year(2025))
        #expect(ask.period(.year, year: 1999) == nil)
        #expect(AskLedger.previous(.year(2026)) == .year(2025))
        #expect(AskLedger.previous(.allTime) == nil)
    }
}
