public import Foundation
public import PennyDomain

/// The rules behind the Inbox's purchases (MAZ-291, cards `iphone-inbox-captured`,
/// `iphone-capture-*`), the same as the web's `features/purchaseInbox/model.ts`: the suggested
/// category, the card's account, the conversion, the match suggestions and Add all. Merchant and
/// card names are untrusted text: nothing here interprets them.
public enum PurchaseInboxRules {
    /// An emailed receipt matches a purchase received this close to it (either side).
    public static let receiptMatchMilliseconds: Int64 = 2 * 86_400_000
    /// An entry matches a purchase dated this many days either side of it.
    public static let entryMatchDays = 1

    static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// The calendar day the purchase happened, in `calendar`'s time zone.
    public static func day(_ capturedAt: Int64, calendar: Calendar = .current) -> PennyDomain.CalendarDate {
        PennyDomain.CalendarDate(date(capturedAt), in: calendar)
    }

    public static func date(_ millis: Int64) -> Date { Date(timeIntervalSince1970: Double(millis) / 1000) }

    // MARK: Category and account

    public struct CategorySuggestion: Equatable, Sendable {
        public enum Source: Equatable, Sendable {
            /// The last expense with the same title.
            case last
            /// Settings › Shortcuts › Default category.
            case chosenDefault
            /// The expense category used most.
            case usual
        }
        public var category: LedgerCategory
        public var source: Source

        public init(category: LedgerCategory, source: Source) {
            self.category = category
            self.source = source
        }
    }

    /// The category Add starts on: the last expense whose title is the merchant (trimmed, ignoring
    /// case), else the default category chosen in Settings › Shortcuts, else the expense category
    /// used most (the first expense category in a new ledger).
    public static func suggestCategory(_ ledger: Ledger, merchant: String, defaultCategoryId: String? = nil)
        -> CategorySuggestion?
    {
        let name = normalized(merchant)
        let expense = Dictionary(
            ledger.categories.filter { $0.kind == .expense }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var last: LedgerEntry?
        for entry in ledger.transactions
        where entry.kind == .expense && normalized(entry.title) == name && expense[entry.categoryId] != nil {
            if entry.date >= (last?.date ?? .earliest) { last = entry }
        }
        if let last, let category = expense[last.categoryId] {
            return CategorySuggestion(category: category, source: .last)
        }
        if let defaultCategoryId, let category = expense[defaultCategoryId] {
            return CategorySuggestion(category: category, source: .chosenDefault)
        }
        return ledger.categoriesByUse(.expense).first.map { CategorySuggestion(category: $0, source: .usual) }
    }

    /// The personal account `card` is mapped to, while that account exists.
    public static func account(forCard card: String?, cards: [WireCardAccount], ledger: Ledger) -> PaymentAccount? {
        guard let card else { return nil }
        let name = normalized(card)
        // A card named like one of your accounts uses it (MAZ-297: another app's purchases carry the
        // app's name, "Amex", as their card).
        guard let mapped = cards.first(where: { normalized($0.card) == name }) else {
            return ledger.accounts.first { normalized($0.name) == name }
        }
        return ledger.accounts.first { $0.id == mapped.accountId }
    }

    /// Whether the card has a mapping to an account that still exists.
    public static func isMapped(_ card: String?, cards: [WireCardAccount], ledger: Ledger) -> Bool {
        account(forCard: card, cards: cards, ledger: ledger) != nil
    }

    // MARK: Conversion

    /// The purchase in home minor units at `rate` (home units per one unit of its currency), or nil
    /// without one.
    public static func homeAmount(_ item: WirePurchaseInboxItem, home: String, rate: String?) -> Int64? {
        if item.currency == home { return item.amount }
        guard let rate,
            let converted = try? Currencies.convertAmount(item.amount, from: item.currency, rate: rate, home: home)
        else { return nil }
        return converted
    }

    /// What the purchase sheet's pages add to a personal expense (`iphone-capture-split-personal`,
    /// `iphone-capture-details`): the personal split (Just me, "split N ways"), a receipt, a
    /// repeat, a trip and a note.
    public struct Extras: Equatable, Sendable {
        public var split: Money.SplitMode
        /// The head count, amount (in the purchase's currency) or percentage for `split`.
        public var shareInput: String
        public var frequency: RecurrenceFrequency?
        public var receipt: ReceiptReference?
        public var tripId: String?
        public var note: String

        public init(
            split: Money.SplitMode = .full, shareInput: String = "", frequency: RecurrenceFrequency? = nil,
            receipt: ReceiptReference? = nil, tripId: String? = nil, note: String = ""
        ) {
            self.split = split
            self.shareInput = shareInput
            self.frequency = frequency
            self.receipt = receipt
            self.tripId = tripId
            self.note = note
        }
    }

    /// The entry form's draft for the purchase, so Add saves through the same rules as Add entry:
    /// the amount as paid, in its own currency with the rate when it isn't `home`, and `extras`.
    /// A purchase in another currency never repeats (recurring rules stay in the home currency).
    public static func draft(
        _ item: WirePurchaseInboxItem, title: String? = nil, categoryId: String, accountId: String?,
        date: PennyDomain.CalendarDate, home: String, rate: RateChoice?, extras: Extras = Extras()
    ) -> EntryDraft {
        let foreign = item.currency != home
        var draft = EntryDraft(
            kind: .expense,
            title: PurchaseCaptureRules.truncated(
                (title ?? item.merchant).trimmingCharacters(in: .whitespacesAndNewlines), to: 100),
            amount: SharedExpenseDraft.amountText(item.amount, currency: item.currency), date: date.description,
            categoryId: categoryId, accountId: accountId, tripId: extras.tripId, note: extras.note,
            split: extras.split, shareInput: extras.split == .full ? "" : extras.shareInput,
            frequency: foreign ? nil : extras.frequency, receipt: extras.receipt,
            currency: foreign ? item.currency : nil)
        if foreign, let rate { draft.applyRate(rate) }
        return draft
    }

    /// The personal share of the purchase under `split`, in the purchase's own currency, or the
    /// rule that refuses it ("split 3 ways" of $54.18 is $18.06).
    public static func personalShare(_ item: WirePurchaseInboxItem, split: Money.SplitMode, input: String)
        throws(LedgerRuleError) -> Int64
    {
        try EntryDraft.share(total: item.amount, currency: item.currency, mode: split, input: input)
    }

    /// Shares typed in the currency the purchase was paid in (`ipad-capture-split-shares`: $20.00,
    /// $11.40, $11.39, $11.39 of $54.18) as amounts in the household's currency, for a shared
    /// expense recorded at `householdTotal`. Each share is scaled and rounded down, then the cents
    /// left over go one each to the largest remainders (ties by member id), so they add up exactly.
    /// Same currency (`paidTotal == householdTotal`) keeps them as typed.
    public static func householdShares(_ paid: [String: Int64], paidTotal: Int64, householdTotal: Int64)
        -> [String: Int64]
    {
        guard paidTotal > 0, paidTotal != householdTotal else { return paid }
        var shares: [String: Int64] = [:]
        var remainders: [(id: String, remainder: Int64)] = []
        for (id, amount) in paid {
            let scaled = amount.multipliedFullWidth(by: householdTotal)
            let (quotient, remainder) = paidTotal.dividingFullWidth(scaled)
            shares[id] = quotient
            remainders.append((id, remainder))
        }
        var left = householdTotal - shares.values.reduce(0, +)
        for entry in remainders.sorted(by: {
            $0.remainder != $1.remainder ? $0.remainder > $1.remainder : $0.id < $1.id
        })
        where left > 0 {
            shares[entry.id, default: 0] += 1
            left -= 1
        }
        return shares
    }

    /// The entry Add saves: an expense titled with the merchant, dated the purchase's day, with the
    /// chosen category and account; in another currency, its original amount and the rate.
    public static func entry(
        _ item: WirePurchaseInboxItem, id: String, title: String? = nil, categoryId: String, accountId: String?,
        date: PennyDomain.CalendarDate, home: String, rate: RateChoice?, receipt: ReceiptReference? = nil
    ) throws(LedgerRuleError) -> LedgerEntry {
        let name = PurchaseCaptureRules.truncated(
            (title ?? item.merchant).trimmingCharacters(in: .whitespacesAndNewlines), to: 100)
        guard !name.isEmpty else { throw .missingTitle }
        if item.currency == home {
            guard Money.isValidAmounts(total: item.amount, share: item.amount) else { throw .invalidAmount }
            return LedgerEntry(
                id: id, title: name, kind: .expense, total: item.amount, share: item.amount, categoryId: categoryId,
                accountId: accountId, date: date, receipt: receipt)
        }
        guard let rate else { throw .missingRate }
        let total = try Currencies.convertAmount(item.amount, from: item.currency, rate: rate.rate, home: home)
        guard Money.isValidAmounts(total: total, share: total) else { throw .invalidAmount }
        return LedgerEntry(
            id: id, title: name, kind: .expense, total: total, share: total, categoryId: categoryId,
            accountId: accountId, date: date, receipt: receipt, originalAmount: item.amount,
            originalCurrency: item.currency, rate: rate.rate, rateStatus: rate.status,
            rateDate: rate.status == .edited ? nil : rate.date)
    }

    // MARK: Matches

    public enum Match: Equatable, Sendable, Identifiable {
        case receipt(WireReceiptInboxItem, apartMilliseconds: Int64)
        case entry(LedgerEntry, sameCard: Bool)

        public var id: String {
            switch self {
            case .receipt(let receipt, _): "receipt:\(receipt.id)"
            case .entry(let entry, _): "entry:\(entry.id)"
            }
        }
    }

    /// What the purchase may be the same as: emailed receipts first, then entries. Nothing is ever
    /// attached without the person choosing it.
    public static func matches(
        _ item: WirePurchaseInboxItem, ledger: Ledger?, receipts: [WireReceiptInboxItem], accountId: String?,
        claimed: Set<String> = [], calendar: Calendar = .current
    ) -> [Match] {
        receiptMatches(item, receipts: receipts)
            + (ledger.map { entryMatches(item, ledger: $0, accountId: accountId, claimed: claimed, calendar: calendar) }
                ?? [])
    }

    /// Emailed receipts waiting to be attached that look like the purchase: received within two
    /// days of it, from a sender whose name or subject has the merchant's name in it (receipts
    /// carry no amount: owner decision, "same merchant").
    static func receiptMatches(_ item: WirePurchaseInboxItem, receipts: [WireReceiptInboxItem]) -> [Match] {
        let name = normalized(item.merchant)
        guard name.count >= 2 else { return [] }
        return
            receipts
            .filter { $0.status != "attached" && abs($0.receivedAt - item.capturedAt) <= receiptMatchMilliseconds }
            .filter {
                normalized(ReceiptInboxText.sender($0)).contains(name) || normalized($0.subject).contains(name)
            }
            .sorted { abs($0.receivedAt - item.capturedAt) < abs($1.receivedAt - item.capturedAt) }
            .map { .receipt($0, apartMilliseconds: abs($0.receivedAt - item.capturedAt)) }
    }

    /// Expenses dated within a day of the purchase for the same amount, in its currency or in home
    /// minor units.
    static func entryMatches(
        _ item: WirePurchaseInboxItem, ledger: Ledger, accountId: String?, claimed: Set<String>, calendar: Calendar
    ) -> [Match] {
        let purchaseDay = day(item.capturedAt, calendar: calendar)
        let home = ledger.currency.rawValue
        func distance(_ entry: LedgerEntry) -> Int { abs(entry.date.days(since: purchaseDay)) }
        return
            ledger.transactions
            .filter { entry in
                guard entry.kind == .expense, !claimed.contains(entry.id), distance(entry) <= entryMatchDays else {
                    return false
                }
                if let original = entry.originalCurrency {
                    return original == item.currency && entry.originalAmount == item.amount
                }
                return item.currency == home && entry.total == item.amount
            }
            .sorted { distance($0) != distance($1) ? distance($0) < distance($1) : $0.title < $1.title }
            .map { .entry($0, sameCard: accountId != nil && $0.accountId == accountId) }
    }

    /// Add all adds every purchase that matches nothing; one with a match stays for review.
    public static func addAllPlan<Item>(_ items: [Item], matched: (Item) -> Bool) -> (add: [Item], stay: [Item]) {
        var add: [Item] = []
        var stay: [Item] = []
        for item in items { if matched(item) { stay.append(item) } else { add.append(item) } }
        return (add, stay)
    }

    // MARK: Words

    /// "a minute apart", "12 minutes apart", "3 hours apart", "a day apart".
    public static func apartText(_ milliseconds: Int64) -> String {
        let minutes = max(1, Int((Double(milliseconds) / 60_000).rounded()))
        if minutes < 60 { return minutes == 1 ? "a minute apart" : "\(minutes) minutes apart" }
        let hours = Int((Double(minutes) / 60).rounded())
        if hours < 24 { return hours == 1 ? "an hour apart" : "\(hours) hours apart" }
        let days = Int((Double(hours) / 24).rounded())
        return days == 1 ? "a day apart" : "\(days) days apart"
    }

    /// "3 purchases to review" (the nudge's body and the spoken count).
    public static func countLabel(_ count: Int) -> String {
        count == 1 ? "1 purchase to review" : "\(count) purchases to review"
    }

    /// "Add 2 expenses".
    public static func addCountLabel(_ count: Int) -> String {
        count == 1 ? "Add 1 expense" : "Add \(count) expenses"
    }

    /// Home's Inbox line: "4 purchases and 2 receipts to review".
    public static func inboxSummary(purchases: Int, receipts: Int) -> String {
        let purchaseText = purchases == 1 ? "1 purchase" : "\(purchases) purchases"
        let receiptText = receipts == 1 ? "1 receipt" : "\(receipts) receipts"
        switch (purchases > 0, receipts > 0) {
        case (true, true): return "\(purchaseText) and \(receiptText) to review"
        case (true, false): return "\(purchaseText) to review"
        case (false, true): return "\(receiptText) to attach"
        case (false, false): return "Nothing to review"
        }
    }
}
