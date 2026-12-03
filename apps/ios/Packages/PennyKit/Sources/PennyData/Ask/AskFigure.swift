public import PennyDomain

/// One figure an open-ended answer can stand on (MAZ-298, `iphone-ask-reasoned`): a total and
/// its scope, with what it was compared with. The tools make one for each number they give the
/// model; the answer's **Based on** lists the ones its text uses, each opening the entries that
/// add up to it.
public struct AskFigure: Hashable, Sendable, Identifiable {
    /// The row's tile.
    public enum Symbol: Hashable, Sendable {
        /// A period's spending (the copper pie).
        case spending
        /// The period it was compared with (gray calendar).
        case comparison
        /// A category's or merchant's tile in the category's color; `dimmed` for the usual
        /// amount it's compared with.
        case category(id: String, icon: String, dimmed: Bool)
        case repeating(dimmed: Bool)
        case trip
        case household
    }

    /// What tapping the row opens.
    public enum Destination: Hashable, Sendable {
        case activity(ActivityFilters)
        /// Repeating charges: the Recurring page.
        case recurring
    }

    /// Stable for the answer: the scope it counts ("category:transport:2026-11-01:2026-11-09").
    public let id: String
    /// "Transport · Nov 1–9".
    public let title: String
    /// "$54.00 on Oct 1–9", "Expenses, your share".
    public let detail: String
    public let amount: Int64
    /// "+$102.00", "+65%", "+$150.65 · +9%"; nil when there's nothing to compare.
    public let change: String?
    public let symbol: Symbol
    public let destination: Destination
    /// The category or merchant the figure is about, drawn in semibold where the answer names it.
    public let subject: String?
    /// The other side of a comparison ("Spending · Oct 1–9" for "Spending · Nov 1–9"): Based on
    /// lists it right after this one.
    public let related: String?

    public init(
        id: String, title: String, detail: String, amount: Int64, change: String? = nil, symbol: Symbol,
        destination: Destination, subject: String? = nil, related: String? = nil
    ) {
        self.related = related
        self.id = id
        self.title = title
        self.detail = detail
        self.amount = amount
        self.change = change
        self.symbol = symbol
        self.destination = destination
        self.subject = subject
    }

    /// What Activity opens for the figure, if it's a filter.
    public var filters: ActivityFilters? {
        if case .activity(let filters) = destination { return filters }
        return nil
    }
}

/// A number a tool gave the model, which the answer may repeat (`AskGuardrail`).
public struct AskEvidence: Hashable, Sendable {
    public enum Value: Hashable, Sendable {
        /// An amount in `currency`'s minor units; signs aren't kept, since the text says "more"
        /// or "less" in words.
        case money(Int64, currency: String)
        /// A percentage, unrounded (8.69 for "+9%").
        case percent(Double)
        /// A count of entries, rides, days or schedules.
        case count(Int)
    }

    public let value: Value
    /// The figure the number belongs to, if any.
    public let figureID: String?

    public init(_ value: Value, figure: String? = nil) {
        self.value = value
        figureID = figure
    }
}
