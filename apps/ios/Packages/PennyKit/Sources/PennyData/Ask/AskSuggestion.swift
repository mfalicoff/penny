public import PennyDomain

/// A question Penny answers without the model (MAZ-298): each maps straight to one query, and its
/// answer gets Penny's fixed sentence (`AskText.sentence`). The suggested questions are fixed
/// (owner decision on the cards, 2026-12-02); only the names a question needs come from the
/// ledger: the newest trip, and the Food & drinks category (or the first expense category).
public struct AskSuggestion: Hashable, Sendable, Identifiable {
    /// The glyph before the question (`iphone-ask-open-suggestions`, `iphone-ask-unavailable`).
    public enum Symbol: Hashable, Sendable {
        case breakdown, biggest, trip, compare, search, trend
        case category(icon: String)
    }

    /// Stable, for accessibility identifiers: `byCategory`, `biggest`, `trip`, `compare`,
    /// `category`, and the follow-ups' own.
    public let id: String
    public let title: String
    public let symbol: Symbol
    public let query: AskQuery

    public init(id: String, title: String, symbol: Symbol, query: AskQuery) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.query = query
    }

    /// The fixed suggested questions, in the cards' order: This month by category, Biggest expense
    /// this year, Trip total for the newest trip (when there is one), this month compared with
    /// last month, and Food & drinks this month.
    public static func fixed(_ ledger: AskLedger, format: AskFormat) -> [AskSuggestion] {
        let month = MonthKey(ledger.today)
        var result = [byCategory(.month(month), format: format)]
        result.append(
            AskSuggestion(
                id: "biggest", title: "Biggest expense this year", symbol: .biggest,
                query: .top(.entry, AskScope(period: .year(ledger.today.year)), limit: 5)))
        if let trip = ledger.latestTrip {
            result.append(
                AskSuggestion(
                    id: "trip", title: "Trip total for \(trip.name)", symbol: .trip,
                    query: .total(AskScope(period: .allTime, tripId: trip.id))))
        }
        if let previous = month.shifted(by: -1) {
            result.append(
                AskSuggestion(
                    id: "compare", title: "\(format.month(month)) compared with \(format.month(previous))",
                    symbol: .compare, query: .compare(AskScope(period: .month(month)), with: .month(previous))))
        }
        let expenses = ledger.report.ledger.categories.filter { $0.kind == .expense }
        if let category = expenses.first(where: { SearchText.normalize($0.name) == "food & drinks" }) ?? expenses.first
        {
            result.append(
                AskSuggestion(
                    id: "category", title: "\(category.name) this month", symbol: .category(icon: category.icon),
                    query: .total(AskScope(period: .month(month), categoryId: category.id))))
        }
        return result
    }

    static func byCategory(_ period: ActivityFilters.Period, format: AskFormat) -> AskSuggestion {
        let title =
            switch format.question(period) {
            case "this month": "This month by category"
            case "this year": "This year by category"
            default: "\(format.period(period)) by category"
            }
        return AskSuggestion(
            id: "byCategory", title: title, symbol: .breakdown, query: .total(AskScope(period: period)))
    }

    /// The follow-up chips under an answer (`iphone-ask-breakdown`, `iphone-ask-empty`): a month's
    /// breakdown offers the month before and its second category; a category, that category over
    /// the year and its month by category; a comparison, the month by category. None for a trip,
    /// a merchant, a household or an account.
    public static func followUps(_ answer: AskAnswer, text: AskText) -> [AskSuggestion] {
        let scope = answer.scope
        guard scope.tripId == nil, scope.merchant == nil, scope.householdId == nil, scope.accountId == nil,
            scope.kind == .expense
        else { return [] }
        let format = text.format
        var result: [AskSuggestion] = []
        switch answer.query {
        case .total where scope.categoryId == nil:
            if let previous = AskLedger.previous(scope.period) {
                result.append(
                    AskSuggestion(
                        id: "compare", title: "Compare with \(format.period(previous))", symbol: .compare,
                        query: .compare(scope, with: previous)))
            }
            if let next = answer.rows.dropFirst().first ?? answer.rows.first {
                var category = scope
                category.categoryId = next.id
                result.append(
                    AskSuggestion(
                        id: "category", title: "\(next.name) \(format.question(scope.period))",
                        symbol: .category(icon: next.icon), query: .total(category)))
            }
        case .total:
            if let name = text.categoryName(scope.categoryId) {
                let year: ActivityFilters.Period = .year(format.today.year)
                if scope.period != year {
                    var wider = scope
                    wider.period = year
                    result.append(
                        AskSuggestion(
                            id: "categoryYear", title: "\(name) \(format.question(year))", symbol: .breakdown,
                            query: .total(wider)))
                }
            }
            var whole = scope
            whole.categoryId = nil
            var breakdown = byCategory(scope.period, format: format)
            breakdown = AskSuggestion(
                id: "byCategory", title: breakdown.title, symbol: .breakdown, query: .total(whole))
            result.append(breakdown)
        case .compare, .top, .list:
            var whole = scope
            whole.categoryId = nil
            let breakdown = byCategory(scope.period, format: format)
            result.append(
                AskSuggestion(
                    id: "byCategory", title: breakdown.title, symbol: .breakdown, query: .total(whole)))
        }
        return result
    }

    /// "Try instead" under I couldn't answer that: the comparison and the breakdown of this month.
    public static func instead(_ ledger: AskLedger, format: AskFormat) -> [AskSuggestion] {
        let fixed = fixed(ledger, format: format)
        return ["compare", "byCategory"].compactMap { id in fixed.first { $0.id == id } }
    }
}
