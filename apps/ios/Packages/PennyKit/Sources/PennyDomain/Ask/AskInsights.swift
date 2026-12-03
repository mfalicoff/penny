// Ask Penny's open-ended questions (MAZ-298, the open-ended cards): the analyses the on-device
// model chains while it looks into a question such as "Why did I spend more this month?". Each
// is pure and computed from the same report as Penny's other answers (`AskLedger.entries`): your
// shares, in the home currency, recorded entries only. The model never computes a number; it
// reads these.

/// A period so far next to the same days of another period ("Nov 1–9" against "Oct 1–9").
public struct AskSameDays: Hashable, Sendable {
    public let scope: AskScope
    public let from: CalendarDate
    public let to: CalendarDate
    public let previousPeriod: ActivityFilters.Period
    public let previousFrom: CalendarDate
    public let previousTo: CalendarDate
    public let total: Int64
    public let count: Int
    public let previousTotal: Int64
    public let previousCount: Int
    /// By category, both sides, the largest increase first; empty for one category.
    public let rows: [AskRow]

    /// Activity's filters for each side, so each lists the entries that add up to its total.
    public var filters: ActivityFilters { Self.scoped(scope, period: scope.period, from: from, to: to) }
    public var previousFilters: ActivityFilters {
        Self.scoped(scope, period: previousPeriod, from: previousFrom, to: previousTo)
    }

    /// `scope`'s filters in `period`, through `to` when that's before the period's end.
    public static func scoped(_ scope: AskScope, period: ActivityFilters.Period, from: CalendarDate, to: CalendarDate)
        -> ActivityFilters
    {
        var filters = scope.filters
        filters.period = period
        let last = ActivityFilters(period: period).dateRange.to
        filters.through = last.map { to < $0 ? to : nil } ?? nil
        return filters
    }
}

/// One month of a trend.
public struct AskTrendPoint: Hashable, Sendable {
    public let month: MonthKey
    public let amount: Int64
    public let count: Int

    public init(month: MonthKey, amount: Int64, count: Int) {
        self.month = month
        self.amount = amount
        self.count = count
    }
}

/// A repeating charge: one of your recurring expenses, or a household's that you share.
public struct AskRepeating: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let categoryId: String
    /// Your share of each occurrence.
    public let share: Int64
    public let frequency: RecurrenceFrequency
    /// What it costs you a month: weekly × 52 / 12 and yearly / 12, rounded to the minor unit.
    public let monthly: Int64
    /// The share of an earlier occurrence when the amount changed since ("went up from $15.49").
    public let previousShare: Int64?
    /// The household it's shared in; nil for your own.
    public let householdName: String?
    /// A paused rule costs nothing now.
    public let active: Bool
}

/// A trip's total, for comparing trips.
public struct AskTripTotal: Hashable, Sendable {
    public let trip: Trip
    public let total: Int64
    public let count: Int
    /// The trip's length in days, counting both ends.
    public let days: Int
    /// The total over the days, rounded to the minor unit.
    public let perDay: Int64
}

/// A household's shared expenses at your share.
public struct AskHouseholdTotal: Hashable, Sendable {
    public let household: AskHousehold
    public let total: Int64
    public let count: Int
}

/// An entry far from what you usually spend there.
public struct AskUnusual: Hashable, Sendable {
    public enum Basis: Hashable, Sendable {
        /// The same merchant (an expense title, `Merchants.key`).
        case merchant(String)
        case category(String)
    }

    public let entry: ReportEntry
    /// The median of the earlier entries it's compared with.
    public let usual: Int64
    /// How many earlier entries the median is of.
    public let samples: Int
    public let basis: Basis
}

extension AskLedger {
    // MARK: Same days

    /// `scope`'s period so far next to the same days of `other`: Nov 1–9 against Oct 1–9 on
    /// Nov 9. A period that has ended is compared whole. Nil for all time.
    public func sameDays(_ scope: AskScope, with other: ActivityFilters.Period) -> AskSameDays? {
        guard let from = ActivityFilters(period: scope.period).dateRange.from,
            let otherFrom = ActivityFilters(period: other).dateRange.from,
            let otherLast = ActivityFilters(period: other).dateRange.to
        else { return nil }
        let (_, spanTo) = span(scope)
        guard let to = spanTo else { return nil }
        let elapsed = to.days(since: from)
        let ended = ActivityFilters(period: scope.period).dateRange.to.map { to >= $0 } ?? true
        let otherTo: CalendarDate
        switch (scope.period, other) {
        case _ where ended:
            otherTo = otherLast
        case (.month, .month(let month)):
            // The same day of the month, or the other month's last day.
            otherTo =
                CalendarDate(
                    year: month.year, month: month.month,
                    day: min(to.day, CalendarDate.daysInMonth(year: month.year, month: month.month))) ?? otherLast
        case (.year, .year(let year)):
            otherTo =
                CalendarDate(
                    year: year, month: to.month,
                    day: min(to.day, CalendarDate.daysInMonth(year: year, month: to.month))) ?? otherLast
        default:
            otherTo = min(otherFrom.adding(days: elapsed), otherLast)
        }
        var scope = scope
        scope.tripId = nil
        let current = entries(scope).filter { $0.date >= from && $0.date <= to }
        var before = scope
        before.period = other
        let previous = entries(before).filter { $0.date >= otherFrom && $0.date <= otherTo }
        let total = current.reduce(Int64(0)) { $0 + $1.share }
        let previousTotal = previous.reduce(Int64(0)) { $0 + $1.share }
        var rows: [AskRow] = []
        if scope.categoryId == nil {
            var now: [String: Int64] = [:]
            var then: [String: Int64] = [:]
            for entry in current { now[entry.categoryId, default: 0] += entry.share }
            for entry in previous { then[entry.categoryId, default: 0] += entry.share }
            rows = report.categories.enumerated()
                .compactMap { index, category -> (Int, AskRow)? in
                    let amount = now[category.id] ?? 0
                    let earlier = then[category.id] ?? 0
                    guard amount > 0 || earlier > 0 else { return nil }
                    return (
                        index,
                        AskRow(
                            id: category.id, name: category.name, icon: category.icon, color: category.color,
                            amount: amount, percent: ReviewPercent.of(amount, total), previous: earlier)
                    )
                }
                .sorted {
                    let lhs = $0.1.amount - ($0.1.previous ?? 0)
                    let rhs = $1.1.amount - ($1.1.previous ?? 0)
                    return lhs != rhs ? lhs > rhs : $0.0 < $1.0
                }
                .map(\.1)
        }
        return AskSameDays(
            scope: scope, from: from, to: to, previousPeriod: other, previousFrom: otherFrom, previousTo: otherTo,
            total: total, count: current.count, previousTotal: previousTotal, previousCount: previous.count,
            rows: rows)
    }

    // MARK: Trends

    /// `scope` month by month: the `months` months up to this one, oldest first. The scope's
    /// period and trip are ignored.
    public func trend(_ scope: AskScope, months: Int) -> [AskTrendPoint] {
        let count = min(max(months, 2), 24)
        let current = MonthKey(today)
        var scope = scope
        scope.tripId = nil
        scope.period = .allTime
        let rows = entries(scope)
        return (0..<count).reversed().compactMap { back -> AskTrendPoint? in
            guard let month = current.shifted(by: -back) else { return nil }
            let inMonth = rows.filter { month.contains($0.date) }
            return AskTrendPoint(month: month, amount: inMonth.reduce(Int64(0)) { $0 + $1.share }, count: inMonth.count)
        }
    }

    // MARK: Repeating charges

    /// Your recurring expenses and the households' repeating expenses you share, active first,
    /// the most expensive a month first.
    public func repeating() -> [AskRepeating] {
        var result: [AskRepeating] = []
        for rule in report.ledger.recurring where rule.kind == .expense {
            let occurrences = report.recorded
                .filter { $0.source == .personal && $0.recurringId == rule.id }
                .sorted(by: ReportEntry.newestFirst)
            let previous = occurrences.prefix(3).first { $0.share != rule.share }?.share
            result.append(
                AskRepeating(
                    id: rule.id, title: rule.title, categoryId: rule.categoryId, share: rule.share,
                    frequency: rule.frequency, monthly: Self.monthly(rule.share, rule.frequency),
                    previousShare: previous,
                    householdName: nil, active: rule.active))
        }
        var shared: [String: [ReportEntry]] = [:]
        var order: [String] = []
        for entry in report.recorded where entry.kind == .expense {
            guard case .shared(let household, _) = entry.source, let rule = entry.recurringId else { continue }
            let key = "\(household)|\(rule)"
            if shared[key] == nil { order.append(key) }
            shared[key, default: []].append(entry)
        }
        for key in order {
            let occurrences = (shared[key] ?? []).sorted(by: ReportEntry.newestFirst)
            guard let latest = occurrences.first else { continue }
            let gap = occurrences.count > 1 ? latest.date.days(since: occurrences[1].date) : 30
            let frequency: RecurrenceFrequency = gap <= 10 ? .weekly : gap >= 300 ? .yearly : .monthly
            let horizon = frequency == .yearly ? 400 : frequency == .weekly ? 21 : 45
            guard today.days(since: latest.date) <= horizon else { continue }
            let previous = occurrences.dropFirst().prefix(2).first { $0.share != latest.share }?.share
            result.append(
                AskRepeating(
                    id: key, title: latest.title, categoryId: latest.categoryId, share: latest.share,
                    frequency: frequency, monthly: Self.monthly(latest.share, frequency), previousShare: previous,
                    householdName: latest.householdName, active: true))
        }
        return result.enumerated()
            .sorted {
                if $0.1.active != $1.1.active { return $0.1.active }
                return $0.1.monthly != $1.1.monthly ? $0.1.monthly > $1.1.monthly : $0.0 < $1.0
            }
            .map(\.1)
    }

    /// What `share` every `frequency` costs a month, rounded half up to the minor unit.
    public static func monthly(_ share: Int64, _ frequency: RecurrenceFrequency) -> Int64 {
        switch frequency {
        case .monthly: share
        case .weekly: (share * 52 + 6) / 12
        case .yearly: (share + 6) / 12
        }
    }

    // MARK: Trips and households

    /// Every personal trip's total, the newest trip first.
    public func tripTotals() -> [AskTripTotal] {
        report.ledger.trips
            .sorted {
                $0.startDate != $1.startDate ? $0.startDate > $1.startDate : JavaScriptText.ordinalLess($0.id, $1.id)
            }
            .map { trip in
                let rows = entries(AskScope(period: .allTime, tripId: trip.id))
                let total = rows.reduce(Int64(0)) { $0 + $1.share }
                let days = max(1, trip.endDate.days(since: trip.startDate) + 1)
                return AskTripTotal(
                    trip: trip, total: total, count: rows.count, days: days,
                    perDay: (total + Int64(days) / 2) / Int64(days))
            }
    }

    /// Each household's shared expenses in `period`, at your share, the largest first.
    public func householdTotals(_ period: ActivityFilters.Period) -> [AskHouseholdTotal] {
        households.enumerated()
            .map { index, household -> (Int, AskHouseholdTotal) in
                let rows = entries(AskScope(period: period, householdId: household.id))
                return (
                    index,
                    AskHouseholdTotal(
                        household: household, total: rows.reduce(Int64(0)) { $0 + $1.share }, count: rows.count)
                )
            }
            .sorted { $0.1.total != $1.1.total ? $0.1.total > $1.1.total : $0.0 < $1.0 }
            .map(\.1)
    }

    // MARK: Unusual entries

    /// Expenses from `from` to `to` far above what you usually spend at the same merchant (at
    /// least twice the median of your last six there, with three or more earlier ones), or else in
    /// the same category (three times the median of the previous 180 days, with five or more).
    /// The difference must also be worth noticing: 10 (merchant) or 25 (category) in the home
    /// currency's major unit. The furthest from usual first.
    public func unusual(from: CalendarDate, to: CalendarDate, limit: Int = 5) -> [AskUnusual] {
        let unit = Self.majorUnit(currency)
        let expenses = report.recorded.filter { $0.kind == .expense && $0.share > 0 }
        var found: [(ratio: Double, item: AskUnusual)] = []
        for entry in expenses where entry.date >= from && entry.date <= to {
            let earlier = expenses.filter {
                $0.id != entry.id && ($0.date < entry.date || ($0.date == entry.date && $0.id < entry.id))
            }
            let key = Merchants.key(entry.title)
            let peers = earlier.filter { !key.isEmpty && Merchants.key($0.title) == key }
                .sorted(by: ReportEntry.newestFirst).prefix(6).map(\.share)
            if peers.count >= 3 {
                let usual = Self.median(Array(peers))
                if usual > 0, entry.share >= usual * 2, entry.share - usual >= 10 * unit {
                    found.append(
                        (
                            Double(entry.share) / Double(usual),
                            AskUnusual(entry: entry, usual: usual, samples: peers.count, basis: .merchant(key))
                        ))
                }
                continue
            }
            let window = entry.date.adding(days: -180)
            let category = earlier.filter { $0.categoryId == entry.categoryId && $0.date >= window }.map(\.share)
            guard category.count >= 5 else { continue }
            let usual = Self.median(category)
            if usual > 0, entry.share >= usual * 3, entry.share - usual >= 25 * unit {
                found.append(
                    (
                        Double(entry.share) / Double(usual),
                        AskUnusual(
                            entry: entry, usual: usual, samples: category.count, basis: .category(entry.categoryId))
                    ))
            }
        }
        return found.sorted {
            $0.ratio != $1.ratio ? $0.ratio > $1.ratio : ReportEntry.newestFirst($0.item.entry, $1.item.entry)
        }
        .prefix(max(1, limit)).map(\.item)
    }

    /// The middle value; for an even count, the mean of the two middle ones rounded half up.
    public static func median(_ values: [Int64]) -> Int64 {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle] + 1) / 2
    }

    /// One unit of `currency` in minor units (100 for CAD, 1 for JPY).
    static func majorUnit(_ currency: Currency) -> Int64 {
        var unit: Int64 = 1
        for _ in 0..<currency.minorUnits { unit *= 10 }
        return unit
    }
}
