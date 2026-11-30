import Foundation
import PennyData
import PennyDesign
import PennyDomain

/// What the household and trip receipt prints (MAZ-296, `iphone-household-receipt`,
/// `iphone-trip-receipt`, the Subtotals slip), as text, from a `HouseholdReceipt` and the household
/// it was made for. Pure, so tests read it without a view. The receipt names people ("Max"), never
/// "You", because it's made to be shared, and never carries notes, receipt files or accounts.
struct PrintedReceiptContent: Equatable {
    struct Line: Equatable, Identifiable {
        let id: String
        /// "NOV 01"
        let date: String
        let title: String
        /// "2,900.00": the receipt's currency, grouped, without a symbol.
        let amount: String
        /// "Max paid", "Max paid · split by amount", "US$29.99 · Jo paid".
        let detail: String
    }

    struct Row: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let amount: String
    }

    struct Category: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let amount: String
        /// 0...100, for the dotted bar.
        let percent: Int
    }

    struct Person: Equatable, Identifiable {
        let id: String
        let name: String
        let paid: String
        let share: String
        /// "+1,439.30", "−755.05", "0.00".
        let net: String
    }

    let name: String
    let isTrip: Bool
    /// "NOVEMBER 1–30, 2026", "NOV 12–19, 2026 · WHOLE TRIP".
    let period: String
    /// "SUN 29 NOV 2026" and "9:41 PM".
    let stampDate: String
    let stampTime: String
    /// "Max · Mira · Jo"
    let members: String
    let currency: String
    /// "APT 2026 11", under the barcode.
    let code: String
    let lines: [Line]
    /// "$3,926.15"
    let total: String
    let shares: [Row]
    /// "SETTLE UP · NOV 30", "SETTLE UP · WHOLE TRIP".
    let settleTitle: String
    let settle: [Row]
    let categories: [Category]
    let people: [Person]
    /// "June 2026" for an empty household month; the trip's name for an empty trip.
    let emptyPeriod: String
    /// "apartment-2026-11", "lisbon": the PDF's and the CSV's name.
    let fileName: String

    var isEmpty: Bool { lines.isEmpty }
    /// "14 ITEMS", "1 ITEM".
    var count: String { "\(lines.count) \(lines.count == 1 ? "ITEM" : "ITEMS")" }
    var kind: String { isTrip ? "Trip receipt" : "Household receipt" }
    /// The Subtotals slip's footnote.
    var subtotalsNote: String { "Subtotals in \(currency), the \(isTrip ? "trip's" : "household's") currency." }

    /// The receipt of `receipt` for `household`. `members` names each id as the receipt prints it;
    /// `modes` is each expense's split mode (`equal`, `exact`, `percent`) for its split note;
    /// `printed` is the date and time stamp.
    init(
        _ receipt: HouseholdReceipt, household: WireHousehold, members: [HouseholdReceipt.Member],
        modes: [String: String], printed: Date, current: Set<String>? = nil, calendar: Calendar = .current,
        locale: Locale = .current
    ) {
        let currency = receipt.currency
        let short = Self.shortNames(members)
        let name = { (id: String) in short[id] ?? HouseholdReceipt.name(members, id) }
        let money = { (cents: Int64) in Self.number(cents, currency: currency, locale: locale) }
        self.name = household.name
        isTrip = household.trip != nil
        self.currency = currency
        let month = receipt.month.flatMap(MonthKey.init)
        if let trip = household.trip, let start = CalendarDate(trip.startDate), let end = CalendarDate(trip.endDate) {
            period = "\(Self.range(start, end, locale: locale)) · whole trip".uppercased(with: locale)
            emptyPeriod = household.name
            settleTitle = "SETTLE UP · WHOLE TRIP"
            code = Self.code(household.name, year: start.year, month: start.month)
            fileName = Self.slug(household.name)
        } else if let month {
            period = "\(Self.monthName(month.month, locale: locale)) 1–\(month.last.day), \(month.year)"
                .uppercased(with: locale)
            emptyPeriod = "\(Self.monthName(month.month, locale: locale)) \(month.year)"
            settleTitle = "SETTLE UP · \(Self.shortDay(month.last, locale: locale))".uppercased(with: locale)
            code = Self.code(household.name, year: month.year, month: month.month)
            fileName = "\(Self.slug(household.name))-\(month)"
        } else {
            period = ""
            emptyPeriod = household.name
            settleTitle = "SETTLE UP"
            code = Self.code(household.name, year: nil, month: nil)
            fileName = Self.slug(household.name)
        }
        var stamp = calendar
        stamp.locale = locale
        stampDate = Self.stampDay(printed, calendar: stamp, locale: locale) ?? ""
        stampTime = Self.spaced(
            printed.formatted(
                Date.FormatStyle(
                    date: .omitted, time: .shortened, locale: locale, calendar: stamp, timeZone: stamp.timeZone))
        ).uppercased(with: locale)
        // The current members, and anyone who left but is on this receipt.
        let involved = Set(receipt.people.map(\.userId))
        self.members = members.filter { current?.contains($0.userId) ?? true || involved.contains($0.userId) }
            .map { short[$0.userId] ?? $0.name }.joined(separator: " · ")
        lines = receipt.lines.map { line in
            var parts: [String] = []
            if let original = line.original {
                parts.append(MoneyFormat.amount(original.amount, currency: original.currency, locale: locale))
            }
            var paid = "\(name(line.payerUserId)) paid"
            if !line.evenSplit {
                let mode = SharedSplitMode(rawValue: modes[line.expenseId] ?? "") ?? .exact
                paid += mode == .percent ? " · split by percent" : " · split by amount"
            }
            parts.append(paid)
            let date = CalendarDate(line.date)
            return Line(
                id: line.expenseId,
                date: date.map { Self.shortDay($0, locale: locale).uppercased(with: locale) } ?? line.date,
                title: line.title, amount: money(line.amountCents), detail: parts.joined(separator: " · "))
        }
        total = MoneyFormat.amount(receipt.totalCents, currency: currency, locale: locale)
        shares = receipt.shares.map { Row(name: name($0.userId), amount: money($0.amountCents)) }
        settle = receipt.settle.map {
            Row(name: "\(name($0.fromUserId)) pays \(name($0.toUserId))", amount: money($0.amountCents))
        }
        categories = receipt.categories.map {
            Category(name: $0.name, amount: money($0.amountCents), percent: $0.percent)
        }
        people = receipt.people.map {
            let net = money($0.netCents.magnitude > 0 ? Int64($0.netCents.magnitude) : 0)
            return Person(
                id: $0.userId, name: name($0.userId), paid: money($0.paidCents), share: money($0.shareCents),
                net: $0.netCents > 0 ? "+" + net : $0.netCents < 0 ? MoneyFormat.minus + net : net)
        }
    }

    /// The members as the receipt prints them, in the household's order: current members, then
    /// anyone who left. A deleted account is "Former member".
    /// The name a receipt prints: the display name, else the email's local part ("cam" for
    /// cam@example.test), so a shared receipt never shows anyone's email; "Former member" for a
    /// deleted account.
    static func printedName(_ member: WireHouseholdMember) -> String {
        let name = member.shownName
        guard !member.isDeleted, name == member.email else { return name }
        return member.email.split(separator: "@").first.map(String.init) ?? HouseholdPeople.formerMember
    }

    static func members(_ people: HouseholdPeople) -> [HouseholdReceipt.Member] {
        (people.current + people.former).map {
            HouseholdReceipt.Member(userId: $0.userId, name: printedName($0))
        }
    }

    /// The receipt's input from what the household page reads: a month's recap for a household,
    /// or the trip's expenses and its whole-trip reimbursements.
    static func input(
        household: WireHousehold, people: HouseholdPeople, expenses: [WireSharedExpense],
        reimbursements: [WireReimbursement], month: MonthKey?
    ) -> HouseholdReceipt.Input {
        HouseholdReceipt.Input(
            currency: household.currency, members: members(people),
            expenses: expenses.map {
                HouseholdReceipt.Expense(
                    id: $0.id, date: $0.date, title: $0.title, totalCents: $0.totalCents, payerUserId: $0.payerUserId,
                    splits: $0.splits.map { SharedShare(userId: $0.userId, amountCents: $0.amountCents) },
                    category: $0.category.name, originalAmount: $0.originalAmount,
                    originalCurrency: $0.originalCurrency, rate: $0.rate)
            },
            reimbursements: reimbursements.map {
                HouseholdReceipt.Transfer(
                    fromUserId: $0.fromUserId, toUserId: $0.toUserId, amountCents: $0.amountCents, month: $0.month)
            },
            month: household.trip == nil ? month.map(\.description) : nil)
    }

    // MARK: Text

    /// The names a till has room for: each member's first name ("Béa" for "Béa Tremblay"), or the
    /// whole name when two members share a first name. "Former member" stays whole. The CSV keeps
    /// the whole names.
    static func shortNames(_ members: [HouseholdReceipt.Member]) -> [String: String] {
        let first = { (name: String) in
            name == HouseholdPeople.formerMember
                ? name : name.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? name
        }
        var counts: [String: Int] = [:]
        for member in members { counts[first(member.name), default: 0] += 1 }
        return Dictionary(
            members.map { ($0.userId, counts[first($0.name), default: 0] > 1 ? $0.name : first($0.name)) },
            uniquingKeysWith: { first, _ in first })
    }

    /// Plain spaces for the narrow and no-break ones a formatter puts in "9:41 PM": the receipt is a
    /// monospaced grid.
    static func spaced(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    /// "2,900.00": grouped, the currency's decimals, no symbol.
    static func number(_ cents: Int64, currency: String, locale: Locale = .current) -> String {
        let units = MoneyFormat.minorUnits(currency)
        let value = Decimal(cents) / Decimal(MoneyFormat.scale(currency))
        return value.formatted(.number.locale(locale).grouping(.automatic).precision(.fractionLength(units)))
    }

    static func monthName(_ month: Int, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let names = calendar.standaloneMonthSymbols
        return names.indices.contains(month - 1) ? names[month - 1] : "\(month)"
    }

    /// "Nov 30"
    static func shortDay(_ date: CalendarDate, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let names = calendar.shortStandaloneMonthSymbols
        let month = names.indices.contains(date.month - 1) ? names[date.month - 1] : "\(date.month)"
        return "\(month.replacingOccurrences(of: ".", with: "")) \(date.day < 10 ? "0" : "")\(date.day)"
    }

    /// "Nov 12–19, 2026", "Oct 30–Nov 2, 2026", "Dec 28, 2026–Jan 3, 2027".
    static func range(_ start: CalendarDate, _ end: CalendarDate, locale: Locale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        let names = calendar.shortStandaloneMonthSymbols
        let month = { (value: Int) in
            (names.indices.contains(value - 1) ? names[value - 1] : "\(value)").replacingOccurrences(of: ".", with: "")
        }
        if start.year != end.year {
            return "\(month(start.month)) \(start.day), \(start.year)–\(month(end.month)) \(end.day), \(end.year)"
        }
        if start.month != end.month {
            return "\(month(start.month)) \(start.day)–\(month(end.month)) \(end.day), \(end.year)"
        }
        return "\(month(start.month)) \(start.day)–\(end.day), \(end.year)"
    }

    /// "SUN 29 NOV 2026", as a till prints it.
    static func stampDay(_ date: Date, calendar: Calendar, locale: Locale) -> String? {
        let parts = calendar.dateComponents([.weekday, .day, .month, .year], from: date)
        guard let weekday = parts.weekday, let day = parts.day, let month = parts.month, let year = parts.year else {
            return nil
        }
        let days = calendar.shortStandaloneWeekdaySymbols
        let months = calendar.shortStandaloneMonthSymbols
        guard days.indices.contains(weekday - 1), months.indices.contains(month - 1) else { return nil }
        let text = "\(days[weekday - 1]) \(day < 10 ? "0" : "")\(day) \(months[month - 1]) \(year)"
        return text.replacingOccurrences(of: ".", with: "").uppercased(with: locale)
    }

    /// "APA 2026 11": the name's first three letters and the period, under the barcode.
    static func code(_ name: String, year: Int?, month: Int?) -> String {
        let letters = name.uppercased().unicodeScalars.filter { CharacterSet.uppercaseLetters.contains($0) }
            .map(Character.init)
        let short = String(letters.prefix(3))
        var parts = [short.isEmpty ? "PNY" : short]
        if let year { parts.append(String(year)) }
        if let month { parts.append(month < 10 ? "0\(month)" : "\(month)") }
        return parts.joined(separator: " ")
    }

    /// "apartment", "chez-moi": lower case letters and digits, with hyphens between words.
    static func slug(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .lowercased()
        var text = ""
        for scalar in folded.unicodeScalars {
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                text.unicodeScalars.append(scalar)
            } else if !text.isEmpty, !text.hasSuffix("-") {
                text.append("-")
            }
        }
        while text.hasSuffix("-") { text.removeLast() }
        return text.isEmpty ? "receipt" : text
    }
}
