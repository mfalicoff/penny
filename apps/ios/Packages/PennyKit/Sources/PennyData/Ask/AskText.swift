import Foundation
public import PennyDomain

/// Penny's own words for an answer (MAZ-298): the fixed sentence a suggested question gets (and
/// any answer whose model sentence can't be used), the scope line under the total, and what Show
/// in Activity opens. Every amount comes from the answer, formatted by `AskFormat`.
public struct AskText: Sendable {
    public let ledger: AskLedger
    public let format: AskFormat

    public init(ledger: AskLedger, format: AskFormat) {
        self.ledger = ledger
        self.format = format
    }

    // MARK: Names

    func categoryName(_ id: String?) -> String? {
        id.flatMap { id in ledger.report.categories.first { $0.id == id }?.name }
    }

    func tripName(_ id: String?) -> String? {
        id.flatMap { id in ledger.report.ledger.trips.first { $0.id == id }?.name }
    }
    func accountName(_ id: String?) -> String? { id.flatMap { ledger.report.ledger.account(id: $0)?.name } }
    func householdName(_ id: String?) -> String? { id.flatMap { id in ledger.households.first { $0.id == id }?.name } }

    static func verb(_ kind: EntryKind, ongoing: Bool) -> String {
        switch kind {
        case .expense: ongoing ? "You've spent" : "You spent"
        case .income: ongoing ? "You've received" : "You received"
        case .investment: ongoing ? "You've invested" : "You invested"
        }
    }

    static func noun(_ kind: EntryKind, count: Int) -> String {
        switch kind {
        case .expense: count == 1 ? "expense" : "expenses"
        case .income: count == 1 ? "income entry" : "income entries"
        case .investment: count == 1 ? "contribution" : "contributions"
        }
    }

    func ongoing(_ period: ActivityFilters.Period) -> Bool {
        switch period {
        case .month(let month): month == MonthKey(format.today)
        case .year(let year): year == format.today.year
        case .allTime: true
        }
    }

    /// "at Metro", "on Montréal weekend", "with Visa", "in Apartment": the words naming a scope's
    /// trip, merchant, household or account, if any.
    func place(_ scope: AskScope) -> String? {
        if let trip = tripName(scope.tripId) { return "on \(trip)" }
        if let merchant = scope.merchant { return "at \(merchant)" }
        if let household = householdName(scope.householdId) { return "in \(household)" }
        if let account = accountName(scope.accountId) { return "with \(account)" }
        return nil
    }

    // MARK: The sentence

    /// Penny's sentence for an answer, used for the suggested questions and whenever the model's
    /// own sentence can't be used.
    public func sentence(_ answer: AskAnswer) -> String {
        let scope = answer.scope
        let money = format.money
        let during = format.during(scope.period)
        let verb = Self.verb(scope.kind, ongoing: ongoing(scope.period))
        let category = categoryName(scope.categoryId)
        if answer.isEmpty {
            let nouns = Self.noun(scope.kind, count: 2)
            if let trip = tripName(scope.tripId) { return "You haven't recorded any expenses on \(trip) yet." }
            if let place = place(scope) { return "You didn't record any \(nouns) \(place) \(during)." }
            if let category {
                return scope.kind == .expense
                    ? "You didn't spend anything on \(category) \(during)."
                    : "You didn't record any \(category) \(during)."
            }
            return "You didn't record any \(nouns) \(during)."
        }
        switch answer.query {
        case .total:
            if let trip = tripName(scope.tripId) {
                let dates = answer.from.flatMap { from in answer.to.map { format.range(from, $0) } }
                return "You spent \(money(answer.total)) on \(trip)\(dates.map { ", \($0)" } ?? ""), "
                    + "across \(answer.count) \(Self.noun(scope.kind, count: answer.count))."
            }
            if let place = place(scope) {
                return "\(verb) \(money(answer.total)) \(place) \(during), "
                    + "across \(answer.count) \(Self.noun(scope.kind, count: answer.count))."
            }
            if let category {
                let whole = answer.rows.reduce(Int64(0)) { $0 + $1.amount }
                return "\(verb) \(money(answer.total)) on \(category) \(format.question(scope.period)), "
                    + "\(ReviewPercent.of(answer.total, whole))% of your \(scope.kind == .expense ? "spending" : "total")."
            }
            guard let top = answer.rows.first else {
                return "\(verb) \(money(answer.total)) \(during)."
            }
            if answer.rows.count == 1 {
                return "\(verb) \(money(answer.total)) \(during), all of it on \(top.name)."
            }
            let most = top.percent > 50 ? "most of it" : "the largest part"
            return "\(verb) \(money(answer.total)) \(during), and \(most), \(money(top.amount)), went to \(top.name)."
        case .top(.entry, _, _):
            guard let biggest = answer.entries.first else { return "" }
            return "Your biggest \(Self.noun(scope.kind, count: 1)) \(format.question(scope.period)) was "
                + "\(biggest.title), \(money(biggest.share)), on \(format.day(biggest.date))."
        case .top(let dimension, _, _):
            guard let top = answer.rows.first else { return "" }
            let what = dimension == .merchant ? "merchant" : "category"
            return "Your top \(what) \(format.question(scope.period)) is \(top.name), "
                + "\(money(top.amount)) of \(money(answer.total))."
        case .compare(_, let other):
            let before = answer.previousTotal ?? 0
            let subject = category.map { " on \($0)" } ?? place(scope).map { " \($0)" } ?? ""
            let head = "\(verb) \(money(answer.total))\(subject) \(during)"
            if before == answer.total {
                return "\(head), the same as \(format.during(other).replacingOccurrences(of: "so far ", with: ""))."
            }
            let difference = money(answer.total > before ? answer.total - before : before - answer.total)
            let direction = answer.total > before ? "more" : "less"
            return "\(head), \(difference) \(direction) than the \(money(before)) "
                + "\(format.during(other).replacingOccurrences(of: "so far ", with: ""))."
        case .list:
            let subject = [category.map { "on \($0)" }, place(scope)].compactMap(\.self).joined(separator: " ")
            let shown = answer.entries.count
            let lead =
                shown == answer.count
                ? "Here \(shown == 1 ? "is your" : "are your \(shown)")"
                : "Here are the latest \(shown) of your \(answer.count)"
            return "\(lead) \(Self.noun(scope.kind, count: shown))\(subject.isEmpty ? "" : " \(subject)") "
                + "\(during), \(money(answer.total)) in all."
        }
    }

    // MARK: Under the total

    /// "Your share · Nov 1–9 · 6 categories", "Your share · Montréal weekend · Personal trip",
    /// "Your share · Oct 1–31 · no Shopping expenses".
    public func scopeLine(_ answer: AskAnswer) -> String {
        let scope = answer.scope
        var parts = ["Your share"]
        if let trip = tripName(scope.tripId) {
            parts += [trip, "Personal trip"]
            return parts.joined(separator: " · ")
        }
        if let from = answer.from, let to = answer.to {
            parts.append(format.range(from, to))
        } else {
            parts.append("All time")
        }
        let noun = Self.noun(scope.kind, count: answer.count)
        if answer.isEmpty {
            parts.append(
                "no \(categoryName(scope.categoryId).map { "\($0) " } ?? "")\(Self.noun(scope.kind, count: 2))")
        } else if case .total = answer.query, scope.categoryId == nil, !answer.rows.isEmpty {
            parts.append("\(answer.rows.count) \(answer.rows.count == 1 ? "category" : "categories")")
        } else if let previous = answer.previousPeriod, let before = answer.previousTotal {
            parts.append("\(format.period(previous)) \(format.money(before))")
        } else {
            parts.append("\(answer.count) \(noun)")
        }
        return parts.joined(separator: " · ")
    }

    /// What Show in Activity opens: "Expenses · November", "Trip · Montréal weekend".
    public func activityLine(_ answer: AskAnswer) -> String {
        let scope = answer.scope
        if let trip = tripName(scope.tripId) { return "Trip · \(trip)" }
        let kind =
            switch scope.kind {
            case .expense: "Expenses"
            case .income: "Income"
            case .investment: "Investments"
            }
        var parts = [kind]
        if let category = categoryName(scope.categoryId) { parts.append(category) }
        if let merchant = scope.merchant { parts.append(merchant) }
        if let household = householdName(scope.householdId) { parts.append(household) }
        if let account = accountName(scope.accountId) { parts.append(account) }
        parts.append(
            {
                switch scope.period {
                case .month(let month): format.month(month)
                case .year(let year): String(year)
                case .allTime: "All time"
                }
            }())
        return parts.joined(separator: " · ")
    }

    /// The working line: "Adding up November…", "Adding up Montréal weekend…".
    public func working(_ query: AskQuery?) -> String {
        guard let query else { return "Adding up your entries…" }
        if let trip = tripName(query.scope.tripId) { return "Adding up \(trip)…" }
        return "Adding up \(format.period(query.scope.period))…"
    }

    // MARK: Couldn't answer

    public static let cannotAnswerTitle = "I couldn't answer that"

    /// What Penny can do, and, for a question about the future, what it can't.
    public static func cannotAnswer(_ question: String) -> String {
        let can = "Penny can total, compare and list what you've already spent."
        let words = Set(SearchText.normalize(question).split(separator: " ").map(String.init))
        let future: Set<String> = ["will", "next", "predict", "forecast", "future", "going", "tomorrow", "budget"]
        return words.isDisjoint(with: future) ? can : "\(can) It can't predict what comes next."
    }

    /// The words "Search for" offers outside Penny's data: the product the question asks about
    /// ("ETF" for "Should I move my savings into ETFs?"), else the question's longest word.
    public static func outOfScopeWords(_ question: String) -> String {
        let words = question.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let products = [
            "etf": "ETF", "etfs": "ETF", "stock": "stock", "stocks": "stocks", "crypto": "crypto", "bitcoin": "bitcoin",
        ]
        for word in words { if let product = products[word.lowercased()] { return product } }
        return searchWords(question)
    }

    /// The words "Search for" offers: the question's longest word that isn't a common one.
    public static func searchWords(_ question: String) -> String {
        let common: Set<String> = [
            "will", "next", "month", "year", "week", "over", "much", "many", "what", "when", "where", "which",
            "spend", "spent", "spending", "money", "with", "from", "this", "last", "that", "have", "does", "about",
            "there", "their", "your", "going", "into", "than", "more", "less", "were", "been", "could", "would",
            "should",
        ]
        let words = question.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let candidates = words.filter { $0.count >= 4 && !common.contains(SearchText.normalize($0)) }
        guard let longest = candidates.max(by: { $0.count < $1.count }) else {
            return question.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return longest.lowercased()
    }
}
