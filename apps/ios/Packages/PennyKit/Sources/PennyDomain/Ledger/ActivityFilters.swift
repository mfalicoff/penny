/// What Activity shows (MAZ-73): a period (month, year or all time), optionally one day of it,
/// a kind, a category and a search query. A value, so the screen, server search and local
/// search all read the same filters, and a server page can be checked against the filters it
/// was asked for.
public struct ActivityFilters: Hashable, Sendable {
    public enum Period: Hashable, Sendable {
        case month(MonthKey)
        case year(Int)
        case allTime
    }

    public var period: Period {
        didSet {
            if let day, !period.contains(day) { self.day = nil }
            if period != oldValue { through = nil }
        }
    }
    /// One day inside `period`; nil for the whole period.
    public var day: CalendarDate?
    public var kind: EntryKind? {
        didSet { if kind != oldValue { categoryId = nil } }
    }
    /// A category of `kind` (cleared when the kind changes).
    public var categoryId: String?
    public var query: String
    /// What an Ask Penny answer narrowed to (MAZ-298), so Show in Activity lists the rows that add
    /// up to it: a personal trip, an account, a household's shared expenses, or a merchant (an
    /// expense title, `Merchants.matches`). Activity shows each as a removable chip.
    public var tripId: String?
    public var accountId: String?
    public var householdId: String?
    public var merchant: String?
    /// The last day an Ask Penny figure counts (MAZ-298, open-ended questions): "Oct 1–9" is
    /// October through Oct 9, so the list adds up to the figure. Nil for the whole period; dropped
    /// when the period changes.
    public var through: CalendarDate?

    public init(
        period: Period, day: CalendarDate? = nil, kind: EntryKind? = nil, categoryId: String? = nil, query: String = "",
        tripId: String? = nil, accountId: String? = nil, householdId: String? = nil, merchant: String? = nil,
        through: CalendarDate? = nil
    ) {
        self.period = period
        self.day = day.flatMap { period.contains($0) ? $0 : nil }
        self.kind = kind
        self.categoryId = categoryId
        self.query = query
        self.tripId = tripId
        self.accountId = accountId
        self.householdId = householdId
        self.merchant = merchant
        self.through = through.flatMap { period.contains($0) ? $0 : nil }
    }

    /// Whether an Ask answer's trip, account, household or merchant narrows the list.
    public var hasAnswerScope: Bool {
        tripId != nil || accountId != nil || householdId != nil || merchant != nil || through != nil
    }

    /// The query as search matches it (normalized), empty when there is nothing to search.
    public var normalizedQuery: String { SearchText.normalize(query) }
    public var hasQuery: Bool { !normalizedQuery.isEmpty }

    /// Whether anything beyond the period narrows the list (for "Clear filters").
    public var isNarrowed: Bool { day != nil || kind != nil || categoryId != nil || hasAnswerScope }

    /// Removes the day, kind, category and an answer's scope; keeps the period and the query.
    public mutating func clearNarrowing() {
        day = nil
        kind = nil
        categoryId = nil
        tripId = nil
        accountId = nil
        householdId = nil
        merchant = nil
        through = nil
    }

    /// The inclusive date bounds a search sends (`from`/`to`); nil means unbounded.
    public var dateRange: (from: CalendarDate?, to: CalendarDate?) {
        if let day { return (day, day) }
        switch period {
        case .month(let month): return (month.first, through ?? month.last)
        case .year(let year):
            return (CalendarDate(year: year, month: 1, day: 1), through ?? CalendarDate(year: year, month: 12, day: 31))
        case .allTime: return (nil, through)
        }
    }

    /// Whether a row passes every filter except the query.
    public func admits(_ entry: ReportEntry) -> Bool {
        (day == nil ? period.contains(entry.date) : entry.date == day) && (kind == nil || entry.kind == kind)
            && (categoryId == nil || entry.categoryId == categoryId) && admitsAnswerScope(entry)
    }

    /// Whether a row is in the trip, account and household, and at the merchant, an answer opened.
    public func admitsAnswerScope(_ entry: ReportEntry) -> Bool {
        if let tripId, entry.tripId != tripId { return false }
        if let through, entry.date > through { return false }
        if let accountId, entry.accountId != accountId { return false }
        if let householdId {
            guard case .shared(let household, _) = entry.source, household == householdId else { return false }
        }
        if let merchant, !Merchants.matches(entry.title, merchant: merchant) { return false }
        return true
    }
}

extension ActivityFilters.Period {
    public func contains(_ date: CalendarDate) -> Bool {
        switch self {
        case .month(let month): month.contains(date)
        case .year(let year): date.year == year
        case .allTime: true
        }
    }
}

/// Activity's rows and the period's totals.
public struct ActivityResult: Equatable, Sendable {
    /// The whole period's recorded totals (your shares). The day, kind, category and query
    /// never change them, so filtering never makes money look different. Income dated after
    /// today is expected (MAZ-136) and left out, so a month's totals equal Home's
    /// `MonthSummary.recorded`.
    public let summary: KindTotals
    /// The period's income dated after today (your shares): listed, but not in `summary`.
    public let expectedIncome: Int64
    /// Matching ledger rows (never previews), newest first then id: chronological, so the
    /// list can group them by day whatever the query. Expected income is listed (and marked).
    public let entries: [ReportEntry]

    public init(summary: KindTotals, expectedIncome: Int64 = 0, entries: [ReportEntry]) {
        self.summary = summary
        self.expectedIncome = expectedIncome
        self.entries = entries
    }
}

extension LedgerReport {
    /// Activity over this device's data (personal entries with pending changes, the demo, or
    /// any shared rows the report holds), searched with the shared normalization and literal
    /// tiers (`FoldedSearchIndex`). Pass the index built for this report.
    ///
    /// - Parameter today: the person's local date. Income dated after it is expected (MAZ-136):
    ///   listed, but left out of `summary` as Home leaves it out of `recorded`. `nil` counts
    ///   every entry.
    public func activity(
        _ filters: ActivityFilters, index: FoldedSearchIndex, today: CalendarDate? = nil
    ) -> ActivityResult {
        let periodEntries = recorded.filter { filters.period.contains($0.date) }
        let needle = FoldedSearchIndex.needle(filters.query)
        let entries =
            periodEntries
            .filter { admits($0, filters) && index.match($0, needle: needle) != nil }
            .sorted(by: ReportEntry.newestFirst)
        let expected = periodEntries.filter { $0.isExpectedIncome(today: today) }
        return ActivityResult(
            summary: KindTotals(periodEntries.filter { !$0.isExpectedIncome(today: today) }),
            expectedIncome: expected.reduce(0) { $0 + $1.share }, entries: entries)
    }

    /// Whether a row passes every filter except the query, as `ActivityFilters.admits(_:)`
    /// but with the category matched by `matchesCategory(_:_:)`.
    public func admits(_ entry: ReportEntry, _ filters: ActivityFilters) -> Bool {
        var others = filters
        others.categoryId = nil
        return others.admits(entry) && matchesCategory(entry, filters.categoryId)
    }

    /// Whether `entry` is in the category `id` (nil: any). A shared row's category is sent by
    /// value (`household-category:…`), so it matches a personal category by name, as the web
    /// Activity does.
    public func matchesCategory(_ entry: ReportEntry, _ id: String?) -> Bool {
        guard let id, entry.categoryId != id else { return true }
        guard entry.source != .personal else { return false }
        let name = categoryName(id)
        return !name.isEmpty && categoryName(entry.categoryId) == name
    }

    /// The period's recorded totals alone (what Activity shows above server results), without
    /// income dated after `today` (MAZ-136).
    public func totals(_ period: ActivityFilters.Period, today: CalendarDate? = nil) -> KindTotals {
        KindTotals(recorded.filter { period.contains($0.date) && !$0.isExpectedIncome(today: today) })
    }
}

extension ReportEntry {
    /// A recorded personal entry as a report row (server search results, entry detail).
    public static func recorded(_ entry: LedgerEntry) -> ReportEntry { ReportEntry(personal: entry, scheduled: false) }

    /// A recorded shared share as a report row.
    public static func shared(_ item: SharedExpenseShare) -> ReportEntry { ReportEntry(shared: item) }

    /// Chronological order: newest date first, then id (the order of every list).
    public static func chronological(_ lhs: ReportEntry, _ rhs: ReportEntry) -> Bool { newestFirst(lhs, rhs) }
}

/// Days of a chronological list, each with its rows and its net (income minus expenses and
/// contributions, your shares), in list order.
public struct ActivityDay: Equatable, Sendable {
    public let date: CalendarDate
    public let entries: [ReportEntry]
    public let net: Int64

    /// Groups `entries` (already chronological) by day, keeping their order.
    public static func group(_ entries: [ReportEntry]) -> [ActivityDay] {
        var result: [ActivityDay] = []
        for entry in entries {
            let signed = entry.kind == .income ? entry.share : -entry.share
            if let last = result.last, last.date == entry.date {
                result[result.count - 1] = ActivityDay(
                    date: last.date, entries: last.entries + [entry], net: last.net + signed)
            } else {
                result.append(ActivityDay(date: entry.date, entries: [entry], net: signed))
            }
        }
        return result
    }
}

/// Unsaved entry drafts kept when a form closes without saving or discarding (a deep link,
/// Settings or the app replacing the sheet), so reopening it restores the work. One draft for
/// a new entry and one per edited entry; a saved or untouched draft is never kept. The shell
/// stores the shelf per account (`LedgerWorkspace.saveDrafts`), so drafts survive a relaunch.
public struct EntryDraftShelf: Hashable, Sendable {
    private var drafts: [String: EntryEditor] = [:]

    public init() {}

    /// A shelf holding `kept`, as read back from storage.
    public init(kept: [EntryEditor]) {
        for editor in kept { keep(editor) }
    }

    /// Every kept draft, in a stable order (by key), for storage.
    public var kept: [EntryEditor] {
        drafts.sorted { $0.key < $1.key }.map(\.value)
    }

    static func key(_ mode: EntryEditor.Mode) -> String {
        switch mode {
        case .new: "new"
        case .edit(let entry): "edit:\(entry.id)"
        }
    }

    /// Keeps `editor` if it holds unsaved work; otherwise forgets any earlier draft for it. A
    /// draft whose save is still running is kept too, as not saved (`EntryEditor.resumable`),
    /// until that save succeeds and the form discards it: if the sheet was replaced meanwhile
    /// and the save then fails, the draft is still here.
    public mutating func keep(_ editor: EntryEditor) {
        let key = Self.key(editor.mode)
        if editor.isDirty, !editor.isSaved {
            drafts[key] = editor.resumable
        } else {
            drafts[key] = nil
        }
    }

    /// The kept draft for a new entry or for editing `entry`, removed from the shelf.
    public mutating func take(_ mode: EntryEditor.Mode) -> EntryEditor? {
        drafts.removeValue(forKey: Self.key(mode))
    }

    public func has(_ mode: EntryEditor.Mode) -> Bool { drafts[Self.key(mode)] != nil }

    public mutating func discard(_ mode: EntryEditor.Mode) { drafts[Self.key(mode)] = nil }
}
