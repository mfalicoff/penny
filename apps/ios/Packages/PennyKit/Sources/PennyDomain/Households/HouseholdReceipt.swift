import Foundation

/// The household and trip receipt (MAZ-296): a till receipt of a household's month or a whole
/// shared trip, computed on the device from the expenses and reimbursements the app already reads.
/// The port of `householdReceipt` and `receiptCsv` (apps/web/src/domain/receipt.ts); golden cases:
/// `contracts/fixtures/receipt.json`.
///
/// All amounts are integers in the household's (or trip's) currency minor units. The receipt never
/// carries notes, receipt files or accounts: its input has none of them.
public struct HouseholdReceipt: Equatable, Sendable {
    public struct Member: Equatable, Sendable {
        public var userId: String
        public var name: String
        public init(userId: String, name: String) {
            self.userId = userId
            self.name = name
        }
    }

    public struct Expense: Equatable, Sendable {
        public var id: String
        public var date: String
        public var title: String
        public var totalCents: Int64
        public var payerUserId: String
        public var splits: [SharedShare]
        public var category: String
        public var deleted: Bool
        public var originalAmount: Int64?
        public var originalCurrency: String?
        public var rate: String?

        public init(
            id: String, date: String, title: String, totalCents: Int64, payerUserId: String, splits: [SharedShare],
            category: String, deleted: Bool = false, originalAmount: Int64? = nil, originalCurrency: String? = nil,
            rate: String? = nil
        ) {
            self.id = id
            self.date = date
            self.title = title
            self.totalCents = totalCents
            self.payerUserId = payerUserId
            self.splits = splits
            self.category = category
            self.deleted = deleted
            self.originalAmount = originalAmount
            self.originalCurrency = originalCurrency
            self.rate = rate
        }
    }

    public struct Transfer: Equatable, Sendable {
        public var fromUserId: String
        public var toUserId: String
        public var amountCents: Int64
        public var month: String?
        public init(fromUserId: String, toUserId: String, amountCents: Int64, month: String? = nil) {
            self.fromUserId = fromUserId
            self.toUserId = toUserId
            self.amountCents = amountCents
            self.month = month
        }
    }

    public struct Input: Equatable, Sendable {
        /// The household's or trip's currency.
        public var currency: String
        /// Members in the order they're shown.
        public var members: [Member]
        public var expenses: [Expense]
        /// Recorded reimbursements, so Settle up says what's still owed.
        public var reimbursements: [Transfer]
        /// A household's month (YYYY-MM); nil for a whole trip.
        public var month: String?

        public init(
            currency: String, members: [Member], expenses: [Expense], reimbursements: [Transfer], month: String? = nil
        ) {
            self.currency = currency
            self.members = members
            self.expenses = expenses
            self.reimbursements = reimbursements
            self.month = month
        }
    }

    public struct Line: Equatable, Sendable {
        public var expenseId: String
        public var date: String
        public var title: String
        public var amountCents: Int64
        public var payerUserId: String
        /// Every share is within a cent of the others: printed without a split note.
        public var evenSplit: Bool
        /// The amount paid in another currency, when it differs from the receipt's.
        public var original: Original?
    }

    public struct Original: Equatable, Sendable {
        public var amount: Int64
        public var currency: String
    }

    public struct Category: Equatable, Sendable {
        public var name: String
        public var amountCents: Int64
        public var percent: Int
    }

    public struct Person: Equatable, Sendable {
        public var userId: String
        public var paidCents: Int64
        public var shareCents: Int64
        public var netCents: Int64
    }

    public struct Payment: Equatable, Sendable {
        public var fromUserId: String
        public var toUserId: String
        public var amountCents: Int64
    }

    public enum Failure: Error, Equatable, Sendable {
        case month
        case doesNotAddUp
        case unbalanced
    }

    public var currency: String
    public var month: String?
    public var lines: [Line]
    public var totalCents: Int64
    /// Each member's share of the total, in member order; members with no share are left out.
    public var shares: [SharedShare]
    /// The suggested payments still owed after recorded reimbursements (empty when even).
    public var settle: [Payment]
    /// The Subtotals page: by category, largest first (ties by name).
    public var categories: [Category]
    /// The Subtotals page: by person, in member order. Net is paid minus share.
    public var people: [Person]

    public var isEmpty: Bool { lines.isEmpty }

    /// JavaScript's string order (UTF-16 code units), as the reference sorts.
    static func before(_ a: String, _ b: String) -> Bool { a.utf16.lexicographicallyPrecedes(b.utf16) }

    /// Whole percent, half away from zero; 0 when the total is 0.
    static func percent(_ part: Int64, of whole: Int64) -> Int {
        guard whole != 0 else { return 0 }
        let value = (part * 200 + whole) / (whole * 2)
        // JavaScript's Math.floor: round toward negative infinity (only positive values here).
        return Int(value)
    }

    /// The members in display order, then anyone else (a former member) by id.
    static func orderedIds(_ members: [Member], _ ids: [String]) -> [String] {
        let known = members.map(\.userId)
        var seen = Set<String>()
        let others = ids.filter { !known.contains($0) && seen.insert($0).inserted }.sorted(by: before)
        return known + others
    }

    public init(_ input: Input) throws(Failure) {
        let month = input.month
        if let month, MonthKey(month) == nil { throw .month }
        let live = input.expenses
            .filter { expense in !expense.deleted && (month.map { String(expense.date.prefix(7)) == $0 } ?? true) }
            .sorted { a, b in
                if a.date != b.date { return Self.before(a.date, b.date) }
                if a.title != b.title { return Self.before(a.title, b.title) }
                return Self.before(a.id, b.id)
            }
        let transfers = input.reimbursements.filter { month == nil || $0.month == nil || $0.month == month }

        // Balances: positive means the household owes the member (households.ts `balancesOf`).
        var balances: [String: Int64] = [:]
        var paid: [String: Int64] = [:]
        var share: [String: Int64] = [:]
        var byCategory: [(name: String, cents: Int64)] = []
        var total: Int64 = 0
        var lines: [Line] = []
        var involved: [String] = []
        for expense in live {
            guard expense.splits.reduce(0, { $0 + $1.amountCents }) == expense.totalCents else { throw .doesNotAddUp }
            total += expense.totalCents
            balances[expense.payerUserId, default: 0] += expense.totalCents
            paid[expense.payerUserId, default: 0] += expense.totalCents
            involved.append(expense.payerUserId)
            if let index = byCategory.firstIndex(where: { $0.name == expense.category }) {
                byCategory[index].cents += expense.totalCents
            } else {
                byCategory.append((expense.category, expense.totalCents))
            }
            for split in expense.splits {
                balances[split.userId, default: 0] -= split.amountCents
                share[split.userId, default: 0] += split.amountCents
                involved.append(split.userId)
            }
            let amounts = expense.splits.map(\.amountCents)
            var original: Original?
            if let amount = expense.originalAmount, let paidIn = expense.originalCurrency, !paidIn.isEmpty,
                paidIn != input.currency
            {
                original = Original(amount: amount, currency: paidIn)
            }
            lines.append(
                Line(
                    expenseId: expense.id, date: expense.date, title: expense.title, amountCents: expense.totalCents,
                    payerUserId: expense.payerUserId,
                    evenSplit: amounts.isEmpty || (amounts.max() ?? 0) - (amounts.min() ?? 0) <= 1, original: original))
        }
        for transfer in transfers {
            balances[transfer.fromUserId, default: 0] += transfer.amountCents
            balances[transfer.toUserId, default: 0] -= transfer.amountCents
        }

        let people = Self.orderedIds(input.members, involved)
            .filter { paid[$0] != nil || share[$0] != nil }
            .map { id in
                Person(
                    userId: id, paidCents: paid[id] ?? 0, shareCents: share[id] ?? 0,
                    netCents: (paid[id] ?? 0) - (share[id] ?? 0))
            }
        let balanceIds = balances.keys.sorted(by: Self.before)
        let order = Dictionary(
            uniqueKeysWithValues: Self.orderedIds(input.members, balanceIds).enumerated().map { ($1, $0) })
        let settle = try Self.suggest(balanceIds.map { ($0, balances[$0] ?? 0) }).sorted { a, b in
            let from = (order[a.fromUserId] ?? 0, order[b.fromUserId] ?? 0)
            if from.0 != from.1 { return from.0 < from.1 }
            return (order[a.toUserId] ?? 0) < (order[b.toUserId] ?? 0)
        }
        self.currency = input.currency
        self.month = month
        self.lines = lines
        self.totalCents = total
        self.shares = people.filter { $0.shareCents > 0 }.map {
            SharedShare(userId: $0.userId, amountCents: $0.shareCents)
        }
        self.settle = settle
        self.categories =
            byCategory
            .map { Category(name: $0.name, amountCents: $0.cents, percent: Self.percent($0.cents, of: total)) }
            .sorted {
                $0.amountCents != $1.amountCents ? $0.amountCents > $1.amountCents : Self.before($0.name, $1.name)
            }
        self.people = people
    }

    /// `suggestReimbursements` (households.ts): greedy matching of the largest debtor with the
    /// largest creditor, ties by id, so at most debtors + creditors − 1 transfers.
    static func suggest(_ balances: [(id: String, cents: Int64)]) throws(Failure) -> [Payment] {
        guard balances.reduce(0, { $0 + $1.cents }) == 0 else { throw .unbalanced }
        let rank = { (a: (id: String, cents: Int64), b: (id: String, cents: Int64)) -> Bool in
            a.cents != b.cents ? a.cents > b.cents : Self.before(a.id, b.id)
        }
        var debtors = balances.filter { $0.cents < 0 }.map { (id: $0.id, cents: -$0.cents) }.sorted(by: rank)
        var creditors = balances.filter { $0.cents > 0 }.sorted(by: rank)
        var payments: [Payment] = []
        var debtor = 0
        var creditor = 0
        while debtor < debtors.count, creditor < creditors.count {
            let amount = min(debtors[debtor].cents, creditors[creditor].cents)
            payments.append(
                Payment(fromUserId: debtors[debtor].id, toUserId: creditors[creditor].id, amountCents: amount))
            debtors[debtor].cents -= amount
            creditors[creditor].cents -= amount
            if debtors[debtor].cents == 0 { debtor += 1 }
            if creditors[creditor].cents == 0 { creditor += 1 }
        }
        return payments
    }

    // MARK: - Text and the CSV

    /// "3926.15" from 392615 cents, "13700" yen, "1.234" dinars: the currency's decimals, no grouping.
    public static func amount(_ minor: Int64, currency: String) -> String {
        let units = Currencies.info(currency)?.minorUnits ?? 2
        let negative = minor < 0
        var digits = String(minor.magnitude)
        if digits.count < units + 1 { digits = String(repeating: "0", count: units + 1 - digits.count) + digits }
        let text = units == 0 ? digits : "\(digits.dropLast(units)).\(digits.suffix(units))"
        return negative ? "-\(text)" : text
    }

    /// A CSV cell as the entries CSV writes it: formula-safe, then quoted when it must be (RFC 4180).
    public static func csvCell(_ value: String) -> String {
        let first = value.unicodeScalars.first
        let text = first.map { "=+-@\t\r".unicodeScalars.contains($0) } == true ? "'" + value : value
        let needsQuotes = text.unicodeScalars.contains { $0 == "\"" || $0 == "," || $0 == "\r" || $0 == "\n" }
        return needsQuotes ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
    }

    /// The name the receipt prints for a member; "Former member" for anyone no longer listed.
    public static func name(_ members: [Member], _ userId: String) -> String {
        members.first { $0.userId == userId }?.name ?? "Former member"
    }

    /// The receipt's Excel export: the entries CSV's format (a UTF-8 byte order mark, CRLF, RFC 4180,
    /// formula-safe text, the currency's decimals) with one row per line, oldest first, and one share
    /// column per member who has a share.
    public static func csv(_ input: Input) throws(Failure) -> String {
        let receipt = try HouseholdReceipt(input)
        let byId = Dictionary(input.expenses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let sharers = receipt.people.map(\.userId)
        let header =
            [
                "Date", "Title", "Category", "Paid by", "Amount", "Currency", "Original amount", "Original currency",
                "Exchange rate",
            ] + sharers.map { "\(name(input.members, $0)) share" }
        let rows: [[String]] = receipt.lines.map { line in
            let expense = byId[line.expenseId]
            let shares = Dictionary(
                (expense?.splits ?? []).map { ($0.userId, $0.amountCents) }, uniquingKeysWith: { first, _ in first })
            return [
                line.date, line.title, expense?.category ?? "", name(input.members, line.payerUserId),
                amount(line.amountCents, currency: receipt.currency), receipt.currency,
                line.original.map { amount($0.amount, currency: $0.currency) } ?? "",
                line.original?.currency ?? "",
                line.original != nil ? (expense?.rate ?? "") : "",
            ] + sharers.map { amount(shares[$0] ?? 0, currency: receipt.currency) }
        }
        return "\u{FEFF}" + ([header] + rows).map { $0.map(csvCell).joined(separator: ",") + "\r\n" }.joined()
    }
}
