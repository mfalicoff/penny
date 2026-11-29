/// Personal recurrence: next occurrences, materializing and schedule previews.
///
/// Occurrence identity is `"{ruleId}:{YYYY-MM-DD}"` (the date the rule produced, not the
/// entry's current date), so an occurrence is recorded at most once per rule and date on any
/// device, and editing or deleting it never brings it back. Shared household recurrence is
/// server-owned (MAZ-59) and never runs here.
public enum Recurrence {
    /// The occurrence after `date`. Weekly adds seven days. Monthly and yearly move one or
    /// twelve calendar months and land on `anchorDay`, or on the month's last day when it is
    /// shorter, so a rule anchored on the 31st goes Jan 31 → Feb 28 (29 in leap years) → Mar 31.
    public static func next(
        after date: CalendarDate, frequency: RecurrenceFrequency, anchorDay: Int
    ) -> CalendarDate {
        switch frequency {
        case .weekly: date.adding(days: 7)
        case .monthly: date.addingMonths(1, day: anchorDay)
        case .yearly: date.addingMonths(12, day: anchorDay)
        }
    }

    /// The id of the entry a rule records for `date`.
    public static func occurrenceID(ruleID: String, date: CalendarDate) -> String { "\(ruleID):\(date)" }

    /// Records every due occurrence of every active rule, through `today` inclusive, and
    /// advances each rule's `nextDate` past `today`.
    ///
    /// Missed dates catch up once. An occurrence whose id already exists is skipped but still
    /// advances `nextDate`, so running this again (or on another device, after a merge) adds
    /// nothing. Paused rules are left untouched. `today` is the device's local calendar day.
    ///
    /// A rule in another currency (contract 2.8.0) records an entry in that currency at the last
    /// rate used for it in the ledger (`Currencies.lastRateUsed`, the entries recorded here
    /// included), else at the rule's own rate dated the occurrence, marked provisional. After a
    /// sync, the rate published for the entry's own date replaces it (`ProvisionalRates` in
    /// PennyData), as for any provisional entry; the person can edit it like any entry's.
    ///
    /// Known limitation: during 2100 an active rule's `nextDate` can advance past 2100-12-31,
    /// which `Ledger.violations` (and the server) then refuse. Materializing has no error path,
    /// so it is not refused here; only a new repeating draft is (`EntryDraft.build`).
    public static func materialize(_ ledger: Ledger, today: CalendarDate) -> Ledger {
        var result = ledger
        var existing = Set(ledger.transactions.map(\.id))
        // Built on the first rule in another currency, then kept up to date as entries are recorded.
        var lastRates: Currencies.LastRates?
        let home = ledger.currency.rawValue
        result.recurring = ledger.recurring.map { rule in
            guard rule.active else { return rule }
            var rule = rule
            while rule.nextDate <= today {
                let id = occurrenceID(ruleID: rule.id, date: rule.nextDate)
                if existing.insert(id).inserted {
                    var entry = occurrence(of: rule, on: rule.nextDate)
                    if let code = rule.originalCurrency, let ruleRate = rule.rate, rule.isForeign {
                        var rates = lastRates ?? Currencies.LastRates(result.transactions)
                        let last = rates.byCurrency[code]
                        entry =
                            Currencies.ruleOccurrence(
                                of: rule, on: rule.nextDate, home: home, rate: last?.rate ?? ruleRate,
                                rateDate: last?.rateDate ?? rule.nextDate) ?? entry
                        rates.note(entry)
                        lastRates = rates
                    }
                    result.transactions.append(entry)
                }
                rule.nextDate = next(after: rule.nextDate, frequency: rule.frequency, anchorDay: rule.anchorDay)
            }
            return rule
        }
        return result
    }

    /// The entries active rules would record from their `nextDate` through `end`, dated on or
    /// after `start`, minus any occurrence the ledger already holds. A preview: it never
    /// changes the ledger, so browsing a future month records nothing and advances nothing.
    /// Previews carry the rule's home amounts only, as the reference's `scheduledEntries`: a rule
    /// in another currency shows what it was saved at, not a rate of its own.
    public static func previews(
        _ ledger: Ledger, from start: CalendarDate, through end: CalendarDate
    ) -> [LedgerEntry] {
        let existing = Set(ledger.transactions.map(\.id))
        var result: [LedgerEntry] = []
        for rule in ledger.recurring where rule.active {
            var date = rule.nextDate
            while date <= end {
                if date >= start, !existing.contains(occurrenceID(ruleID: rule.id, date: date)) {
                    result.append(homeOccurrence(of: rule, on: date))
                }
                date = next(after: date, frequency: rule.frequency, anchorDay: rule.anchorDay)
            }
        }
        return result
    }

    /// The entry a rule records on `date` before any rate of the ledger is applied (the
    /// reference's `occurrenceOf`). Rules carry no trip or receipt, so neither does the
    /// occurrence; a missing account stays missing. The participant count is copied. A rule in
    /// another currency gives its amount, currency and rate, provisional and dated `date`;
    /// `materialize` replaces the rate with the ledger's last one for that currency.
    public static func occurrence(of rule: RecurringRule, on date: CalendarDate) -> LedgerEntry {
        var entry = homeOccurrence(of: rule, on: date)
        if rule.isForeign {
            entry.originalAmount = rule.originalAmount
            entry.originalCurrency = rule.originalCurrency
            entry.rate = rule.rate
            entry.rateStatus = .provisional
            entry.rateDate = date
        }
        return entry
    }

    private static func homeOccurrence(of rule: RecurringRule, on date: CalendarDate) -> LedgerEntry {
        LedgerEntry(
            id: occurrenceID(ruleID: rule.id, date: date), title: rule.title, kind: rule.kind, total: rule.total,
            share: rule.share, participants: rule.participants, categoryId: rule.categoryId, accountId: rule.accountId,
            date: date, note: rule.note,
            recurringId: rule.id)
    }
}
