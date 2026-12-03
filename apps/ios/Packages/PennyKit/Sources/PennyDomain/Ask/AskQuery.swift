// Ask Penny (MAZ-298): the queries a plain-language question becomes, and the answers Penny
// computes for them. On the device, the model only chooses a query (`AskQuery`) and phrases the
// answer around Penny's result (`AskAnswer`); every amount here comes from the ledger rules
// Insights and the recap use (`LedgerReport`): your shares, in the home currency, recorded
// entries only (no scheduled previews, no income dated after today).

/// What a query counts: a period, a kind (expenses unless asked otherwise), and optionally one
/// category, merchant, personal trip, household or account.
public struct AskScope: Hashable, Sendable {
    public var period: ActivityFilters.Period
    public var kind: EntryKind
    public var categoryId: String?
    /// A merchant: an expense title (`Merchants.matches`).
    public var merchant: String?
    /// A personal trip. Its expenses count whatever the period (the trip's own dates).
    public var tripId: String?
    /// A household: only its shared expenses, at your share.
    public var householdId: String?
    public var accountId: String?

    public init(
        period: ActivityFilters.Period, kind: EntryKind = .expense, categoryId: String? = nil, merchant: String? = nil,
        tripId: String? = nil, householdId: String? = nil, accountId: String? = nil
    ) {
        self.period = period
        self.kind = kind
        self.categoryId = categoryId
        self.merchant = merchant
        self.tripId = tripId
        self.householdId = householdId
        self.accountId = accountId
    }

    /// Activity's filters for this scope: Show in Activity opens them, so the list adds up to the
    /// answer. A trip lists all of its expenses, so its period is all time.
    public var filters: ActivityFilters {
        ActivityFilters(
            period: tripId == nil ? period : .allTime, kind: kind, categoryId: categoryId, tripId: tripId,
            accountId: accountId, householdId: householdId, merchant: merchant)
    }
}

/// The breakdowns and rankings a query can ask for.
public enum AskDimension: String, Hashable, Sendable, CaseIterable {
    case category
    case merchant
    /// Single entries, largest first ("the biggest expense").
    case entry
}

/// One of Penny's queries.
public enum AskQuery: Hashable, Sendable {
    /// The total of a scope, with its categories (or, for a trip, merchant, household or account,
    /// its entries).
    case total(AskScope)
    /// The top categories, merchants or entries of a scope.
    case top(AskDimension, AskScope, limit: Int)
    /// A scope's total next to the same scope in another period.
    case compare(AskScope, with: ActivityFilters.Period)
    /// The scope's entries, newest first.
    case list(AskScope, limit: Int)

    public var scope: AskScope {
        switch self {
        case .total(let scope), .top(_, let scope, _), .compare(let scope, _), .list(let scope, _): scope
        }
    }
}

/// One bar of an answer's breakdown: a category or a merchant.
public struct AskRow: Hashable, Sendable, Identifiable {
    /// A category id, or a merchant's key.
    public let id: String
    public let name: String
    /// The category's icon and color; empty for a merchant.
    public let icon: String
    public let color: String
    public let amount: Int64
    /// Whole percent of the answer's total (`ReviewPercent.of`).
    public let percent: Int
    /// What the previous period spent here, for a comparison; nil otherwise.
    public let previous: Int64?

    public init(
        id: String, name: String, icon: String = "", color: String = "", amount: Int64, percent: Int,
        previous: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.amount = amount
        self.percent = percent
        self.previous = previous
    }
}

/// What Penny computed for a query. Every amount is your share in the home currency.
public struct AskAnswer: Hashable, Sendable {
    public let query: AskQuery
    /// The scope's total (for `.top(.entry, …)`, the largest entry).
    public let total: Int64
    /// How many entries the total adds up.
    public let count: Int
    /// The dates counted: the period from its first day to today when it's under way, or the
    /// trip's dates. Nil for all time.
    public let from: CalendarDate?
    public let to: CalendarDate?
    /// The breakdown, largest first; empty when the answer lists entries instead.
    public let rows: [AskRow]
    /// The row the question was about (a category asked for), drawn in full among the others.
    public let highlightedRowID: String?
    /// The entries the answer lists, in the order shown.
    public let entries: [ReportEntry]
    /// For a comparison: the other period and its total.
    public let previousPeriod: ActivityFilters.Period?
    public let previousTotal: Int64?

    public init(
        query: AskQuery, total: Int64, count: Int, from: CalendarDate?, to: CalendarDate?, rows: [AskRow] = [],
        highlightedRowID: String? = nil, entries: [ReportEntry] = [], previousPeriod: ActivityFilters.Period? = nil,
        previousTotal: Int64? = nil
    ) {
        self.query = query
        self.total = total
        self.count = count
        self.from = from
        self.to = to
        self.rows = rows
        self.highlightedRowID = highlightedRowID
        self.entries = entries
        self.previousPeriod = previousPeriod
        self.previousTotal = previousTotal
    }

    /// Nothing in the scope: a real answer ($0.00), not an error.
    public var isEmpty: Bool { count == 0 }
    public var scope: AskScope { query.scope }
    /// What Show in Activity opens.
    public var filters: ActivityFilters { scope.filters }
}
