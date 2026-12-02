/// A household Ask can name: its id and name.
public struct AskHousehold: Hashable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// Ask Penny's query layer (MAZ-298): the person's report (their ledger with their shared shares
/// joined in, `LedgerReport`) and today, answering `AskQuery`s. Pure and synchronous, so the
/// same numbers come out of a typed question, a suggested one and Siri.
public struct AskLedger: Sendable {
    public let report: LedgerReport
    public let today: CalendarDate
    /// The households Ask can name: the directory's, then any only the shared rows name.
    public let households: [AskHousehold]

    public init(report: LedgerReport, today: CalendarDate, households: [AskHousehold] = []) {
        self.report = report
        self.today = today
        var known = households
        var ids = Set(households.map(\.id))
        for entry in report.recorded {
            guard case .shared(let id, _) = entry.source, let name = entry.householdName, !name.isEmpty,
                ids.insert(id).inserted
            else { continue }
            known.append(AskHousehold(id: id, name: name))
        }
        self.households = known
    }

    public var currency: Currency { report.ledger.currency }

    // MARK: Answers

    public func answer(_ query: AskQuery) -> AskAnswer {
        let scope = query.scope
        let rows = entries(scope)
        let total = rows.reduce(Int64(0)) { $0 + $1.share }
        let (from, to) = span(scope)
        switch query {
        case .total:
            if Self.listsEntries(scope) {
                return AskAnswer(
                    query: query, total: total, count: rows.count, from: from, to: to,
                    entries: Array(rows.sorted(by: ReportEntry.newestFirst).prefix(Self.entryLimit)))
            }
            var whole = scope
            whole.categoryId = nil
            let breakdown = categoryRows(scope.categoryId == nil ? rows : entries(whole))
            return AskAnswer(
                query: query, total: total, count: rows.count, from: from, to: to, rows: breakdown,
                highlightedRowID: scope.categoryId.flatMap { id in breakdown.first { $0.id == id }?.id })
        case .top(.category, _, let limit):
            return AskAnswer(
                query: query, total: total, count: rows.count, from: from, to: to,
                rows: Array(categoryRows(rows).prefix(max(1, limit))))
        case .top(.merchant, _, let limit):
            let merchants = Merchants.totals(rows).prefix(max(1, limit)).map {
                AskRow(id: $0.key, name: $0.name, amount: $0.amount, percent: ReviewPercent.of($0.amount, total))
            }
            return AskAnswer(query: query, total: total, count: rows.count, from: from, to: to, rows: merchants)
        case .top(.entry, _, let limit):
            let largest = rows.sorted { $0.share != $1.share ? $0.share > $1.share : ReportEntry.newestFirst($0, $1) }
            return AskAnswer(
                query: query, total: largest.first?.share ?? 0, count: rows.count, from: from, to: to,
                entries: Array(largest.prefix(max(1, limit))))
        case .compare(_, let other):
            var before = scope
            before.period = other
            before.tripId = nil
            let previous = entries(before)
            let previousTotal = previous.reduce(Int64(0)) { $0 + $1.share }
            let changes =
                scope.categoryId == nil
                ? CategoryChange.compare(current: spending(rows), previous: spending(previous), limit: nil)
                    .filter { $0.current > 0 }
                    .map {
                        AskRow(
                            id: $0.categoryId, name: $0.name, icon: $0.icon, color: $0.color, amount: $0.current,
                            percent: $0.share, previous: $0.previous)
                    } : []
            return AskAnswer(
                query: query, total: total, count: rows.count, from: from, to: to, rows: changes,
                previousPeriod: other, previousTotal: previousTotal)
        case .list(_, let limit):
            return AskAnswer(
                query: query, total: total, count: rows.count, from: from, to: to,
                entries: Array(rows.sorted(by: ReportEntry.newestFirst).prefix(max(1, limit))))
        }
    }

    /// Entries an answer lists at most; Show in Activity lists the rest.
    public static let entryLimit = 20

    /// A trip, merchant, household or account answer lists its entries instead of categories.
    static func listsEntries(_ scope: AskScope) -> Bool {
        scope.tripId != nil || scope.merchant != nil || scope.householdId != nil || scope.accountId != nil
    }

    /// The recorded rows a scope counts: your shares, no previews, no income dated after today.
    public func entries(_ scope: AskScope) -> [ReportEntry] {
        let filters = scope.filters
        return report.recorded.filter { entry in
            entry.kind == scope.kind && !entry.isExpectedIncome(today: today)
                && (scope.tripId != nil || scope.period.contains(entry.date))
                && report.matchesCategory(entry, scope.categoryId) && filters.admitsAnswerScope(entry)
        }
    }

    /// The dates an answer covers: a trip's dates, or the period up to today while it's under way.
    public func span(_ scope: AskScope) -> (from: CalendarDate?, to: CalendarDate?) {
        if let id = scope.tripId, let trip = report.ledger.trips.first(where: { $0.id == id }) {
            return (trip.startDate, trip.endDate)
        }
        let range = ActivityFilters(period: scope.period).dateRange
        guard let from = range.from, let to = range.to else { return (nil, nil) }
        return (from, from <= today && today < to ? today : to)
    }

    func spending(_ rows: [ReportEntry]) -> [CategorySpending] {
        categoryRows(rows).compactMap { row in
            report.categories.first { $0.id == row.id }.map { CategorySpending($0, amount: row.amount) }
        }
    }

    /// Rows by category in the report's category order, largest first (`LedgerReport.spending`'s
    /// order, for any kind).
    func categoryRows(_ rows: [ReportEntry]) -> [AskRow] {
        var amounts: [String: Int64] = [:]
        for entry in rows { amounts[entry.categoryId, default: 0] += entry.share }
        let total = rows.reduce(Int64(0)) { $0 + $1.share }
        return report.categories.enumerated()
            .compactMap { index, category -> (Int, AskRow)? in
                guard let amount = amounts[category.id], amount > 0 else { return nil }
                return (
                    index,
                    AskRow(
                        id: category.id, name: category.name, icon: category.icon, color: category.color,
                        amount: amount, percent: ReviewPercent.of(amount, total))
                )
            }
            .sorted { $0.1.amount != $1.1.amount ? $0.1.amount > $1.1.amount : $0.0 < $1.0 }
            .map(\.1)
    }

    // MARK: Names

    /// The category a question names, preferring `kind`: the same name (normalized), else one
    /// whose name holds the words, else one whose name starts with them.
    public func category(named name: String, kind: EntryKind? = nil) -> LedgerCategory? {
        let preferred = report.categories.filter { kind == nil || $0.kind == kind }
        return Self.best(name, in: preferred, name: \.name) ?? Self.best(name, in: report.categories, name: \.name)
    }

    public func trip(named name: String) -> Trip? { Self.best(name, in: report.ledger.trips, name: \.name) }
    public func account(named name: String) -> PaymentAccount? {
        Self.best(name, in: report.ledger.accounts, name: \.name)
    }
    public func household(named name: String) -> AskHousehold? { Self.best(name, in: households, name: \.name) }

    /// The merchant a question names: the top merchant at those words, all time, else nil.
    public func merchant(named name: String) -> Merchants.Total? {
        let rows = report.recorded.filter { $0.kind == .expense && Merchants.matches($0.title, merchant: name) }
        guard !rows.isEmpty else { return nil }
        let key = Merchants.key(name)
        let totals = Merchants.totals(rows)
        return totals.first { $0.key == key } ?? totals.first
    }

    /// The newest personal trip that has started (the suggested "Trip total"), else the next one.
    public var latestTrip: Trip? {
        let trips = report.ledger.trips.sorted {
            $0.startDate != $1.startDate ? $0.startDate > $1.startDate : JavaScriptText.ordinalLess($0.id, $1.id)
        }
        return trips.first { $0.startDate <= today } ?? trips.last
    }

    static func best<Item>(_ query: String, in items: [Item], name: (Item) -> String) -> Item? {
        let key = SearchText.normalize(query)
        guard !key.isEmpty else { return nil }
        if let exact = items.first(where: { SearchText.normalize(name($0)) == key }) { return exact }
        if let words = items.first(where: { Merchants.matches(name($0), merchant: query) }) { return words }
        return items.first { SearchText.normalize(name($0)).hasPrefix(key) }
    }

    // MARK: Periods

    /// A period a question names, relative to today. `month` 1–12 with an optional `year` (without
    /// one, the latest such month that has started); `year` alone is that year.
    public func period(_ name: AskPeriodName, month: Int? = nil, year: Int? = nil) -> ActivityFilters.Period? {
        let current = MonthKey(today)
        switch name {
        case .thisMonth: return .month(current)
        case .lastMonth: return current.shifted(by: -1).map { .month($0) }
        case .thisYear: return .year(today.year)
        case .lastYear: return .year(today.year - 1)
        case .allTime: return .allTime
        case .month:
            guard let month else { return nil }
            if let year { return MonthKey(year: year, month: month).map { .month($0) } }
            let key = MonthKey(year: today.year, month: month)
            if let key, key <= current { return .month(key) }
            return MonthKey(year: today.year - 1, month: month).map { .month($0) }
        case .year:
            guard let year, (2000...2100).contains(year) else { return nil }
            return .year(year)
        }
    }

    /// The period before `period`: the month before, the year before; nil for all time.
    public static func previous(_ period: ActivityFilters.Period) -> ActivityFilters.Period? {
        switch period {
        case .month(let month): month.shifted(by: -1).map { .month($0) }
        case .year(let year): .year(year - 1)
        case .allTime: nil
        }
    }
}

/// The periods a question can name.
public enum AskPeriodName: String, Hashable, Sendable, CaseIterable {
    case thisMonth, lastMonth, thisYear, lastYear, allTime, month, year
}
