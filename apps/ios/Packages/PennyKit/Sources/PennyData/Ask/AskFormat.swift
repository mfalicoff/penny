public import Foundation
public import PennyDomain

/// How Ask Penny writes amounts and dates (MAZ-298): the home currency with its own decimals, as
/// `MoneyFormat.amount` draws them on screen, and the cards' short dates ("Nov 1–9", "Oct 3–5").
/// The same text goes to the model in a tool's result and into Penny's own sentences, so an
/// amount the model repeats is the amount on screen.
public struct AskFormat: Sendable {
    public let currency: String
    public let today: PennyDomain.CalendarDate
    public let locale: Locale

    public init(currency: String, today: PennyDomain.CalendarDate, locale: Locale = .current) {
        self.currency = currency
        self.today = today
        self.locale = locale
    }

    /// "$1,883.35", "¥13,700".
    public func money(_ cents: Int64) -> String {
        let digits = Currency(rawValue: currency)?.minorUnits ?? 2
        var scale = Decimal(1)
        for _ in 0..<digits { scale *= 10 }
        let value = Decimal(cents.magnitude) / scale
        let text = value.formatted(.currency(code: currency).locale(locale).precision(.fractionLength(digits)))
        return cents < 0 ? "\u{2212}" + text : text
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar
    }

    /// "November"; "November 2025" outside the current year.
    public func month(_ month: MonthKey) -> String {
        let name = calendar.standaloneMonthSymbols[month.month - 1]
        return month.year == today.year ? name : "\(name) \(month.year)"
    }

    /// "Nov".
    func shortMonth(_ month: Int) -> String { calendar.shortStandaloneMonthSymbols[month - 1] }

    /// "Nov 9"; "Nov 9, 2025" outside the current year.
    public func day(_ date: PennyDomain.CalendarDate) -> String {
        let text = "\(shortMonth(date.month)) \(date.day)"
        return date.year == today.year ? text : "\(text), \(date.year)"
    }

    /// The cards' ranges: "Nov 1–9", "Oct 3–5", "Jan 1–Nov 9", "Dec 28, 2025–Jan 3, 2026".
    public func range(_ from: PennyDomain.CalendarDate, _ to: PennyDomain.CalendarDate) -> String {
        if from == to { return day(from) }
        if from.year == to.year, from.month == to.month {
            let text = "\(shortMonth(from.month)) \(from.day)–\(to.day)"
            return from.year == today.year ? text : "\(text), \(from.year)"
        }
        if from.year == to.year {
            let text = "\(shortMonth(from.month)) \(from.day)–\(shortMonth(to.month)) \(to.day)"
            return from.year == today.year ? text : "\(text), \(from.year)"
        }
        return "\(shortMonth(from.month)) \(from.day), \(from.year)–\(shortMonth(to.month)) \(to.day), \(to.year)"
    }

    /// The period as a sentence names it: "November", "2025", "all time".
    public func period(_ period: ActivityFilters.Period) -> String {
        switch period {
        case .month(let key): month(key)
        case .year(let year): String(year)
        case .allTime: "all time"
        }
    }

    /// The period after a verb: "so far in November" while it's under way, "in October",
    /// "so far this year", "in 2025", "in all".
    public func during(_ period: ActivityFilters.Period) -> String {
        switch period {
        case .month(let key):
            key == MonthKey(today) ? "so far in \(month(key))" : "in \(month(key))"
        case .year(let year):
            year == today.year ? "so far this year" : "in \(year)"
        case .allTime: "in all"
        }
    }

    /// The period in a question: "this month", "last month", "October", "this year", "2025".
    public func question(_ period: ActivityFilters.Period) -> String {
        switch period {
        case .month(let key):
            if key == MonthKey(today) { return "this month" }
            if key == MonthKey(today).shifted(by: -1) { return "last month" }
            return month(key)
        case .year(let year):
            if year == today.year { return "this year" }
            if year == today.year - 1 { return "last year" }
            return String(year)
        case .allTime: return "all time"
        }
    }
}
