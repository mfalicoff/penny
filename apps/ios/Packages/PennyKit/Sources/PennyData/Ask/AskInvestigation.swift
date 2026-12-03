import Foundation
public import PennyDomain

/// One "Looking into it" line (`iphone-ask-investigating`): written by Penny from a tool call's
/// arguments, never by the model, so it can't hold a figure.
public struct AskStep: Hashable, Sendable, Identifiable {
    public let id: Int
    /// "Checking Groceries", while the model reads the result.
    public let doing: String
    /// "Checked Groceries", once it has moved on.
    public let done: String
    /// One of Penny's structured queries (total, top, compare, list), not an investigation:
    /// alone, it reads as the working card ("Adding up November…").
    public let query: AskQuery?

    public init(id: Int, doing: String, done: String, query: AskQuery? = nil) {
        self.id = id
        self.doing = doing
        self.done = done
        self.query = query
    }

    /// The line for one of the structured queries.
    static func words(for query: AskQuery, text: AskText) -> (doing: String, done: String) {
        let scope = query.scope
        let period = text.format.period(scope.period)
        let subject =
            text.tripName(scope.tripId) ?? text.categoryName(scope.categoryId) ?? scope.merchant
            ?? text.householdName(scope.householdId) ?? text.accountName(scope.accountId)
        switch query {
        case .total:
            if let subject { return ("Checking \(subject)", "Checked \(subject)") }
            return ("Adding up \(period)", "Added up \(period)")
        case .top(.entry, _, _):
            return ("Finding the biggest expenses", "Found the biggest expenses")
        case .top(.merchant, _, _):
            return ("Ranking \(period)'s merchants", "Ranked \(period)'s merchants")
        case .top:
            return ("Ranking \(period)'s categories", "Ranked \(period)'s categories")
        case .compare(_, let other):
            let other = text.format.period(other)
            return ("Comparing \(period) with \(other)", "Compared \(period) with \(other)")
        case .list:
            return ("Listing \(subject ?? period)", "Listed \(subject ?? period)")
        }
    }
}

/// The dates an unusual-entries check looks at.
public enum AskWindow: String, Hashable, Sendable, CaseIterable {
    case thisWeek, lastWeek, thisMonth, lastMonth
}

/// An open-ended tool call (MAZ-298, open-ended questions): the analyses the model chains while
/// it looks into a question. Names are resolved as for `AskRequest`.
public enum AskProbe: Hashable, Sendable {
    /// A period so far against the same days of another (the one before when nil), optionally for
    /// one category or merchant.
    case sameDays(
        period: AskPeriodName, month: Int? = nil, year: Int? = nil, other: AskPeriodName? = nil,
        otherMonth: Int? = nil, category: String? = nil, merchant: String? = nil)
    /// A category or a merchant (or all spending) month by month.
    case trend(category: String? = nil, merchant: String? = nil, months: Int = 6)
    /// Repeating charges: your recurring expenses and the households' you share.
    case repeating
    /// Every trip's total.
    case trips
    /// Each household's shared expenses in a period, at your share.
    case households(period: AskPeriodName, month: Int? = nil, year: Int? = nil)
    /// Expenses far from their usual amount.
    case unusual(AskWindow)
}

/// A tool result being written: each number goes into the text as Penny formats it and into the
/// evidence the guardrail checks the answer against, tied to its figure.
struct AskNotes {
    let format: AskFormat
    var evidence: [AskEvidence] = []
    var figures: [AskFigure] = []

    init(format: AskFormat) {
        self.format = format
    }

    mutating func add(_ figure: AskFigure) {
        if !figures.contains(where: { $0.id == figure.id }) { figures.append(figure) }
    }

    /// "$1,883.35".
    mutating func money(_ amount: Int64, _ figure: String?) -> String {
        evidence.append(AskEvidence(.money(Int64(amount.magnitude), currency: format.currency), figure: figure))
        return format.money(amount)
    }

    /// "+$150.65", "−$12.00".
    mutating func signedMoney(_ amount: Int64, _ figure: String?) -> String {
        let text = money(Int64(amount.magnitude), figure)
        return amount < 0 ? "\u{2212}\(text)" : "+\(text)"
    }

    /// A whole percent already rounded ("77%").
    mutating func whole(_ percent: Int, _ figure: String?) -> String {
        evidence.append(AskEvidence(.percent(Double(percent)), figure: figure))
        return "\(percent)%"
    }

    /// A change from `before` to `after`, unrounded in the evidence and whole in the text ("+9%").
    mutating func change(after: Int64, before: Int64, _ figure: String?) -> String? {
        guard before > 0 else { return nil }
        let exact = Double(after - before) / Double(before) * 100
        evidence.append(AskEvidence(.percent(exact), figure: figure))
        if let rounded = ReviewPercent.change(after: after, before: before) {
            evidence.append(AskEvidence(.percent(Double(rounded)), figure: figure))
            return rounded < 0 ? "\u{2212}\(-rounded)%" : "+\(rounded)%"
        }
        return nil
    }

    mutating func count(_ value: Int, _ figure: String?) -> String {
        evidence.append(AskEvidence(.count(value), figure: figure))
        return String(value)
    }

    /// The numbers Penny's own sentence for `answer` can say, so the model may repeat them.
    mutating func vouch(for answer: AskAnswer, figure: String, text: AskText) {
        _ = money(answer.total, figure)
        _ = count(answer.count, figure)
        _ = count(answer.entries.count, figure)
        if let before = answer.previousTotal {
            _ = money(before, figure)
            _ = money(answer.total - before, figure)
            _ = change(after: answer.total, before: before, figure)
        }
        if let top = answer.rows.first {
            _ = money(top.amount, figure)
            _ = whole(top.percent, figure)
        }
        if answer.scope.categoryId != nil {
            let whole = answer.rows.reduce(Int64(0)) { $0 + $1.amount }
            _ = self.whole(ReviewPercent.of(answer.total, whole), figure)
        }
        if let first = answer.entries.first { _ = money(first.share, figure) }
    }
}

/// The figures each tool result makes, in the cards' words.
struct AskFigures {
    let text: AskText
    var format: AskFormat { text.format }

    func range(_ from: PennyDomain.CalendarDate?, _ to: PennyDomain.CalendarDate?) -> String {
        guard let from, let to else { return "All time" }
        return format.range(from, to)
    }

    func symbol(_ categoryId: String?, dimmed: Bool = false) -> AskFigure.Symbol {
        guard let id = categoryId, let category = text.ledger.report.categories.first(where: { $0.id == id }) else {
            return .spending
        }
        return .category(id: category.id, icon: category.icon, dimmed: dimmed)
    }

    static func kindWords(_ kind: EntryKind) -> String {
        switch kind {
        case .expense: "Expenses, your share"
        case .income: "Income"
        case .investment: "Investments"
        }
    }

    /// A structured answer's total: "Spending · Nov 1–9", "Groceries · Nov 1–9", "Montréal weekend".
    func total(_ answer: AskAnswer) -> AskFigure {
        let scope = answer.scope
        let dates = range(answer.from, answer.to)
        let subject =
            text.tripName(scope.tripId) ?? text.categoryName(scope.categoryId) ?? scope.merchant
            ?? text.householdName(scope.householdId) ?? text.accountName(scope.accountId)
        let name = subject ?? (scope.kind == .expense ? "Spending" : Self.kindWords(scope.kind))
        let title = scope.tripId != nil ? name : "\(name) · \(dates)"
        var change: String?
        if let before = answer.previousTotal {
            var notes = AskNotes(format: format)
            let difference = notes.signedMoney(answer.total - before, nil)
            change = [difference, notes.change(after: answer.total, before: before, nil)].compactMap(\.self)
                .joined(separator: " · ")
        }
        let detail: String =
            if scope.tripId != nil {
                "Trip · \(dates)"
            } else if let before = answer.previousTotal, let other = answer.previousPeriod {
                "\(format.money(before)) in \(format.period(other))"
            } else {
                Self.kindWords(scope.kind)
            }
        let symbol: AskFigure.Symbol =
            scope.tripId != nil
            ? .trip
            : scope.householdId != nil
                ? .household : scope.categoryId != nil ? self.symbol(scope.categoryId) : .spending
        return AskFigure(
            id: "total:\(Self.key(scope)):\(dates)", title: title, detail: detail, amount: answer.total, change: change,
            symbol: symbol, destination: .activity(scope.filters), subject: subject)
    }

    /// One row of a breakdown: a category ("Groceries · Nov 1–9") or a merchant.
    func row(_ row: AskRow, of answer: AskAnswer) -> AskFigure {
        var scope = answer.scope
        let dates = range(answer.from, answer.to)
        let isCategory = !row.color.isEmpty || text.categoryName(row.id) != nil
        if isCategory { scope.categoryId = row.id } else { scope.merchant = row.name }
        return AskFigure(
            id: "total:\(Self.key(scope)):\(dates)", title: "\(row.name) · \(dates)",
            detail: "\(row.percent)% of \(format.money(answer.total))",
            amount: row.amount, symbol: isCategory ? symbol(row.id) : .spending, destination: .activity(scope.filters),
            subject: row.name)
    }

    /// One entry: "Taxi Coop · Nov 4", "Transport · Visa".
    func entry(_ entry: ReportEntry) -> AskFigure {
        let category = text.categoryName(entry.categoryId)
        let account = text.accountName(entry.accountId) ?? entry.householdName
        let period: ActivityFilters.Period = .month(MonthKey(entry.date))
        return AskFigure(
            id: "entry:\(entry.id)", title: "\(entry.title) · \(format.day(entry.date))",
            detail: [category, account].compactMap(\.self).joined(separator: " · "), amount: entry.share,
            symbol: symbol(entry.categoryId),
            destination: .activity(
                ActivityFilters(period: period, day: entry.date, kind: entry.kind, merchant: entry.title)),
            subject: entry.title)
    }

    /// A stable key for a scope, for figure ids.
    static func key(_ scope: AskScope) -> String {
        [
            scope.kind.rawValue, scope.categoryId ?? "", scope.merchant.map(Merchants.key) ?? "", scope.tripId ?? "",
            scope.householdId ?? "", scope.accountId ?? "",
        ].joined(separator: ":")
    }
}

extension AskToolbox {
    // MARK: Open-ended tools

    /// Runs one open-ended call and returns what the model reads.
    public func probe(_ probe: AskProbe) -> String {
        state.withLock { $0.probes.append(probe) }
        var notes = AskNotes(format: text.format)
        let output: String
        switch probe {
        case .sameDays(let period, let month, let year, let other, let otherMonth, let category, let merchant):
            output = sameDays(
                period: period, month: month, year: year, other: other, otherMonth: otherMonth, category: category,
                merchant: merchant, notes: &notes)
        case .trend(let category, let merchant, let months):
            output = trend(category: category, merchant: merchant, months: months, notes: &notes)
        case .repeating:
            step(("Checking repeating charges", "Checked repeating charges"))
            output = repeating(notes: &notes)
        case .trips:
            step(("Comparing your trips", "Compared your trips"))
            output = trips(notes: &notes)
        case .households(let period, let month, let year):
            output = households(period: period, month: month, year: year, notes: &notes)
        case .unusual(let window):
            step(("Looking for unusual entries", "Looked for unusual entries"))
            output = unusual(window, notes: &notes)
        }
        commit(output, notes)
        return output
    }

    private var maker: AskFigures { AskFigures(text: text) }
    private var format: AskFormat { text.format }

    private func sameDays(
        period: AskPeriodName, month: Int?, year: Int?, other: AskPeriodName?, otherMonth: Int?, category: String?,
        merchant: String?, notes: inout AskNotes
    ) -> String {
        guard let current = ledger.period(period, month: month, year: year), current != .allTime else {
            return "That period needs a month (1–12) or a year, and can't be all time. Call the tool again."
        }
        let previous = other.flatMap { ledger.period($0, month: otherMonth, year: nil) } ?? AskLedger.previous(current)
        guard let previous, previous != current else {
            return "A comparison needs two different periods. Call the tool again."
        }
        var scope = AskScope(period: current)
        if let name = clean(category) {
            guard let found = ledger.category(named: name, kind: .expense) else {
                let known = ledger.report.categories.filter { $0.kind == .expense }.map(\.name)
                return "Penny has no category called “\(name)”. Its categories: \(names(known))."
            }
            scope.categoryId = found.id
            scope.kind = found.kind
        }
        if let name = clean(merchant) {
            guard ledger.merchant(named: name) != nil else {
                let top = Merchants.totals(ledger.report.recorded).prefix(15).map(\.name)
                return "No expense title matches “\(name)”. Frequent merchants: \(names(top))."
            }
            scope.merchant = name
        }
        let subject = text.categoryName(scope.categoryId) ?? scope.merchant
        let nowName = format.period(current)
        let thenName = format.period(previous)
        step(
            subject.map { ("Checking \($0)", "Checked \($0)") }
                ?? ("Comparing \(nowName) with \(thenName)", "Compared \(nowName) with \(thenName)"))
        guard let result = ledger.sameDays(scope, with: previous) else {
            return "Penny can't compare those periods. Call the tool again."
        }
        let now = format.range(result.from, result.to)
        let then = format.range(result.previousFrom, result.previousTo)
        let key = AskFigures.key(scope)
        // The two sides: "Spending · Nov 1–9" (with its change) and "Spending · Oct 1–9".
        let name = subject ?? "Spending"
        let currentID = "total:\(key):\(now)"
        let previousID = "total:\(key):\(then)"
        var lines: [String] = []
        let difference = result.total - result.previousTotal
        let change = notes.change(after: result.total, before: result.previousTotal, currentID)
        let differenceText = notes.money(Int64(difference.magnitude), currentID)
        let changeLine = [
            difference == 0 ? nil : (difference > 0 ? "+" : "\u{2212}") + format.money(Int64(difference.magnitude)),
            change,
        ].compactMap(\.self).joined(separator: " · ")
        lines.append(
            "\(name), \(now): \(notes.money(result.total, currentID)) across \(notes.count(result.count, currentID)) entries. "
                + "The same days of \(thenName), \(then): \(notes.money(result.previousTotal, previousID)) "
                + "across \(notes.count(result.previousCount, previousID)) entries. "
                + (difference == 0
                    ? "No change."
                    : "\(differenceText) \(difference > 0 ? "more" : "less")\(change.map { " (\($0))" } ?? "")."))
        notes.add(
            AskFigure(
                id: currentID, title: "\(name) · \(now)",
                detail: subject == nil ? "Expenses, your share" : "\(format.money(result.previousTotal)) on \(then)",
                amount: result.total, change: changeLine.isEmpty ? nil : changeLine,
                symbol: subject == nil ? .spending : maker.symbol(scope.categoryId),
                destination: .activity(result.filters), subject: subject, related: subject == nil ? previousID : nil))
        notes.add(
            AskFigure(
                id: previousID, title: "\(name) · \(then)",
                detail: subject == nil ? "The same days in \(thenName)" : "\(format.money(result.total)) on \(now)",
                amount: result.previousTotal,
                symbol: subject == nil ? .comparison : maker.symbol(scope.categoryId, dimmed: true),
                destination: .activity(result.previousFilters), subject: subject))
        if !result.rows.isEmpty {
            var categories: [String] = []
            for row in result.rows.prefix(8) {
                var rowScope = scope
                rowScope.categoryId = row.id
                let id = "total:\(AskFigures.key(rowScope)):\(now)"
                let before = row.previous ?? 0
                let rowDifference = row.amount - before
                let rowChange = notes.change(after: row.amount, before: before, id)
                let words =
                    rowDifference == 0
                    ? "no change"
                    : "\(notes.money(Int64(rowDifference.magnitude), id)) \(rowDifference > 0 ? "more" : "less")\(rowChange.map { " (\($0))" } ?? "")"
                categories.append(
                    "\(row.name) \(notes.money(row.amount, id)) against \(notes.money(before, id)), \(words)")
                // A large change reads in money; a modest one as a percentage (the cards).
                let changeText: String? =
                    rowDifference == 0
                    ? nil
                    : (rowChange == nil || abs(Double(rowDifference) / Double(max(before, 1))) > 1)
                        ? (rowDifference > 0 ? "+" : "\u{2212}") + format.money(Int64(rowDifference.magnitude))
                        : rowChange
                var filters = AskSameDays.scoped(rowScope, period: current, from: result.from, to: result.to)
                filters.categoryId = row.id
                notes.add(
                    AskFigure(
                        id: id, title: "\(row.name) · \(now)", detail: "\(format.money(before)) on \(then)",
                        amount: row.amount, change: changeText, symbol: maker.symbol(row.id),
                        destination: .activity(filters), subject: row.name))
            }
            lines.append("By category, largest increase first: " + categories.joined(separator: "; ") + ".")
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    private func trend(category: String?, merchant: String?, months: Int, notes: inout AskNotes) -> String {
        var scope = AskScope(period: .allTime)
        if let name = clean(category) {
            guard let found = ledger.category(named: name) else {
                let known = ledger.report.categories.filter { $0.kind == .expense }.map(\.name)
                return "Penny has no category called “\(name)”. Its categories: \(names(known))."
            }
            scope.categoryId = found.id
            scope.kind = found.kind
        }
        if let name = clean(merchant) {
            guard ledger.merchant(named: name) != nil else {
                let top = Merchants.totals(ledger.report.recorded).prefix(15).map(\.name)
                return "No expense title matches “\(name)”. Frequent merchants: \(names(top))."
            }
            scope.merchant = name
        }
        let subject = text.categoryName(scope.categoryId) ?? scope.merchant
        let name = subject ?? "Spending"
        step(("Checking \(name) by month", "Checked \(name) by month"))
        let points = ledger.trend(scope, months: months)
        var parts: [String] = []
        var previous: AskTrendPoint?
        for point in points {
            let monthName = format.month(point.month)
            let short = format.shortMonth(point.month.month)
            let id = "total:\(AskFigures.key(scope)):\(point.month)"
            var monthScope = scope
            monthScope.period = .month(point.month)
            let change = previous.flatMap { notes.change(after: point.amount, before: $0.amount, id) }
            parts.append(
                "\(monthName) \(notes.money(point.amount, id))\(change.map { " (\($0) on the month before)" } ?? "")")
            notes.add(
                AskFigure(
                    id: id, title: "\(name) · \(short)",
                    detail: previous.map { "\(format.money($0.amount)) in \(format.month($0.month))" }
                        ?? "Expenses, your share",
                    amount: point.amount, change: change, symbol: maker.symbol(scope.categoryId),
                    destination: .activity(monthScope.filters), subject: subject))
            previous = point
        }
        let full = points.dropLast()
        var lines = ["\(name) by month, oldest first: " + parts.joined(separator: "; ") + "."]
        if !full.isEmpty {
            let sum = full.reduce(Int64(0)) { $0 + $1.amount }
            let average = (sum + Int64(full.count) / 2) / Int64(full.count)
            let id = "average:\(AskFigures.key(scope)):\(full.count)"
            lines.append(
                "Average of the \(notes.count(full.count, id)) full months: \(notes.money(average, id)) a month.")
            var averageScope = scope
            averageScope.period = .allTime
            notes.add(
                AskFigure(
                    id: id, title: "\(name) · average", detail: "A month, over the last \(full.count) months",
                    amount: average, symbol: maker.symbol(scope.categoryId, dimmed: true),
                    destination: .activity(averageScope.filters), subject: subject))
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    private func repeating(notes: inout AskNotes) -> String {
        let charges = ledger.repeating()
        guard !charges.isEmpty else { return "The person has no repeating charges." }
        let active = charges.filter(\.active)
        let monthly = active.reduce(Int64(0)) { $0 + $1.monthly }
        let totalID = "repeating:all"
        var lines = [
            "\(notes.count(active.count, totalID)) active repeating charges cost "
                + "\(notes.money(monthly, totalID)) a month in all."
        ]
        notes.add(
            AskFigure(
                id: totalID, title: "Repeating charges",
                detail: "\(active.count) \(active.count == 1 ? "schedule" : "schedules") · monthly", amount: monthly,
                symbol: .repeating(dimmed: false), destination: .recurring, subject: "Repeating charges"))
        for charge in charges.prefix(12) {
            let id = "repeating:\(charge.id)"
            var words = "\(charge.title): \(notes.money(charge.share, id)) \(charge.frequency.rawValue)"
            if charge.frequency != .monthly { words += ", \(notes.money(charge.monthly, id)) a month" }
            if let household = charge.householdName { words += ", your share in \(household)" }
            if let before = charge.previousShare {
                words += ", was \(notes.money(before, id))"
                _ = notes.money(charge.share - before, id)
                _ = notes.change(after: charge.share, before: before, id)
            }
            if !charge.active { words += ", paused (costs nothing now)" }
            lines.append(words + ".")
            let detail =
                [
                    "Repeats \(charge.frequency.rawValue)", charge.householdName.map { "your share in \($0)" },
                    charge.previousShare.map { "was \(format.money($0))" }, charge.active ? nil : "paused",
                ]
                .compactMap(\.self).joined(separator: " · ")
            notes.add(
                AskFigure(
                    id: id, title: charge.title, detail: detail, amount: charge.share,
                    symbol: .repeating(dimmed: true), destination: .recurring, subject: charge.title))
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    private func trips(notes: inout AskNotes) -> String {
        let trips = ledger.tripTotals()
        guard !trips.isEmpty else { return "The person has no trips." }
        var lines = ["Trips, newest first:"]
        for item in trips.prefix(10) {
            let id = "trip:\(item.trip.id)"
            let dates = format.range(item.trip.startDate, item.trip.endDate)
            let upcoming = item.trip.startDate > format.today
            lines.append(
                "\(item.trip.name) (\(dates), \(notes.count(item.days, id)) days\(upcoming ? ", not started yet" : "")): "
                    + "\(notes.money(item.total, id)) across \(notes.count(item.count, id)) expenses, "
                    + "\(notes.money(item.perDay, id)) a day.")
            notes.add(
                AskFigure(
                    id: id, title: item.trip.name, detail: "Trip · \(dates) · \(format.money(item.perDay)) a day",
                    amount: item.total, symbol: .trip,
                    destination: .activity(AskScope(period: .allTime, tripId: item.trip.id).filters),
                    subject: item.trip.name))
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    private func households(period name: AskPeriodName, month: Int?, year: Int?, notes: inout AskNotes) -> String {
        guard let period = ledger.period(name, month: month, year: year) else {
            return "That period needs a month (1–12) or a year. Call the tool again."
        }
        step(("Checking households", "Checked households"))
        let totals = ledger.householdTotals(period)
        guard !totals.isEmpty else { return "The person isn't in any household." }
        let periodName = format.period(period)
        var lines = ["Shared expenses at the person's share, \(periodName):"]
        for item in totals {
            let scope = AskScope(period: period, householdId: item.household.id)
            let id = "total:\(AskFigures.key(scope)):\(periodName)"
            lines.append(
                "\(item.household.name): \(notes.money(item.total, id)) across \(notes.count(item.count, id)) expenses."
            )
            notes.add(
                AskFigure(
                    id: id, title: "\(item.household.name) · \(periodName)", detail: "Shared expenses, your share",
                    amount: item.total, symbol: .household, destination: .activity(scope.filters),
                    subject: item.household.name))
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    private func unusual(_ window: AskWindow, notes: inout AskNotes) -> String {
        let today = format.today
        let month = MonthKey(today)
        let (from, to): (PennyDomain.CalendarDate, PennyDomain.CalendarDate) =
            switch window {
            // A week is the last seven days, so on a Monday "this week" still holds last Wednesday.
            case .thisWeek: (today.adding(days: -6), today)
            case .lastWeek: (today.adding(days: -13), today.adding(days: -7))
            case .thisMonth: (month.first, today)
            case .lastMonth:
                month.shifted(by: -1).map { ($0.first, $0.last) } ?? (month.first, today)
            }
        let found = ledger.unusual(from: from, to: to)
        let dates = format.range(from, to)
        guard !found.isEmpty else {
            return "Nothing unusual from \(dates): every expense is close to what the person usually spends there.\n"
                + Self.useOnly
        }
        var lines = ["Expenses far from the usual amount, \(dates):"]
        for item in found {
            let entry = maker.entry(item.entry)
            notes.add(entry)
            let usualID = "usual:\(item.entry.id)"
            let place: String
            let usualTitle: String
            let destination: ActivityFilters
            switch item.basis {
            case .merchant:
                place = "at \(item.entry.title)"
                usualTitle = "\(item.entry.title) · usual"
                destination = ActivityFilters(period: .allTime, kind: .expense, merchant: item.entry.title)
            case .category(let id):
                let name = text.categoryName(id) ?? "that category"
                place = "in \(name)"
                usualTitle = "\(name) · usual"
                destination = ActivityFilters(period: .allTime, kind: .expense, categoryId: id)
            }
            let weekday = format.weekday(item.entry.date)
            lines.append(
                "\(item.entry.title) on \(weekday), \(format.day(item.entry.date)): \(notes.money(item.entry.share, entry.id)). "
                    + "Usual \(place): \(notes.money(item.usual, usualID)), the median of the last "
                    + "\(notes.count(item.samples, usualID)).")
            let noun = Self.noun(item.entry.categoryId, text: text)
            notes.add(
                AskFigure(
                    id: usualID, title: usualTitle, detail: "Median of your last \(item.samples) \(noun)",
                    amount: item.usual, symbol: maker.symbol(item.entry.categoryId, dimmed: true),
                    destination: .activity(destination), subject: item.entry.title))
        }
        lines.append(Self.useOnly)
        return lines.joined(separator: "\n")
    }

    /// "rides" for transport, "entries" otherwise: what the usual amount is a median of.
    static func noun(_ categoryId: String, text: AskText) -> String {
        let category = text.ledger.report.categories.first { $0.id == categoryId }
        let transport: Set<String> = [
            "bus-outline", "car-outline", "train-outline", "car-sport-outline", "bicycle-outline",
        ]
        return category.map { transport.contains($0.icon) } == true ? "rides" : "entries"
    }

    static let useOnly = "Use only these figures, written exactly as here. Penny lists them under your answer."

    // MARK: The context summary

    /// What the model knows before it calls a tool (the on-device context is small, so never the
    /// whole ledger): this month so far against the same days of last month, the top categories,
    /// the repeating charges, current and upcoming trips, and the households this month. Its
    /// numbers are evidence too.
    public func summary() -> String {
        var notes = AskNotes(format: format)
        let today = format.today
        let month = MonthKey(today)
        var lines: [String] = []
        if let previous = month.shifted(by: -1),
            let same = ledger.sameDays(AskScope(period: .month(month)), with: .month(previous))
        {
            let now = format.range(same.from, same.to)
            let then = format.range(same.previousFrom, same.previousTo)
            let id = "total:\(AskFigures.key(AskScope(period: .month(month)))):\(now)"
            let previousID = "total:\(AskFigures.key(AskScope(period: .month(month)))):\(then)"
            let change = notes.change(after: same.total, before: same.previousTotal, id)
            let difference = same.total - same.previousTotal
            lines.append(
                "Spending \(now): \(notes.money(same.total, id)); \(then): \(notes.money(same.previousTotal, previousID))"
                    + (difference == 0
                        ? "."
                        : ", \(notes.money(Int64(difference.magnitude), id)) \(difference > 0 ? "more" : "less")\(change.map { " (\($0))" } ?? "").")
            )
            let changeLine = [
                difference == 0 ? nil : (difference > 0 ? "+" : "\u{2212}") + format.money(Int64(difference.magnitude)),
                change,
            ].compactMap(\.self).joined(separator: " · ")
            notes.add(
                AskFigure(
                    id: id, title: "Spending · \(now)", detail: "Expenses, your share", amount: same.total,
                    change: changeLine.isEmpty ? nil : changeLine, symbol: .spending,
                    destination: .activity(same.filters), related: previousID))
            notes.add(
                AskFigure(
                    id: previousID, title: "Spending · \(then)", detail: "The same days in \(format.month(previous))",
                    amount: same.previousTotal, symbol: .comparison, destination: .activity(same.previousFilters)))
            let top = same.rows.filter { $0.amount > 0 }.sorted { $0.amount > $1.amount }.prefix(3)
            var parts: [String] = []
            for row in top {
                var scope = AskScope(period: .month(month))
                scope.categoryId = row.id
                let rowID = "total:\(AskFigures.key(scope)):\(now)"
                let filters = AskSameDays.scoped(scope, period: .month(month), from: same.from, to: same.to)
                let detail = "\(format.money(row.previous ?? 0)) on \(then)"
                notes.add(
                    AskFigure(
                        id: rowID, title: "\(row.name) · \(now)", detail: detail, amount: row.amount,
                        symbol: maker.symbol(row.id), destination: .activity(filters), subject: row.name))
                parts.append("\(row.name) \(notes.money(row.amount, rowID))")
            }
            if !parts.isEmpty { lines.append("Top categories \(now): " + parts.joined(separator: ", ") + ".") }
        }
        let charges = ledger.repeating().filter(\.active)
        if !charges.isEmpty {
            let monthly = charges.reduce(Int64(0)) { $0 + $1.monthly }
            lines.append(
                "Repeating charges: \(notes.count(charges.count, "repeating:all")) active, "
                    + "\(notes.money(monthly, "repeating:all")) a month.")
            notes.add(
                AskFigure(
                    id: "repeating:all", title: "Repeating charges",
                    detail: "\(charges.count) \(charges.count == 1 ? "schedule" : "schedules") · monthly",
                    amount: monthly, symbol: .repeating(dimmed: false), destination: .recurring,
                    subject: "Repeating charges"))
        }
        let trips = ledger.tripTotals().filter { $0.trip.endDate >= today.adding(days: -60) }.prefix(3)
        if !trips.isEmpty {
            lines.append(
                "Recent and upcoming trips: "
                    + trips.map {
                        "\($0.trip.name) (\(format.range($0.trip.startDate, $0.trip.endDate)))"
                    }.joined(separator: ", ") + ".")
        }
        if !ledger.households.isEmpty {
            lines.append("Households: \(ledger.households.prefix(5).map(\.name).joined(separator: ", ")).")
        }
        let output = lines.joined(separator: "\n")
        commit(output, notes)
        return output
    }
}

extension AskFormat {
    /// "Wednesday".
    public func weekday(_ date: PennyDomain.CalendarDate) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        return calendar.weekdaySymbols[(date.mondayBasedWeekday + 1) % 7]
    }
}
