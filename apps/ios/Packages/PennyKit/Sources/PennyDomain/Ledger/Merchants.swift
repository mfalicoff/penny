/// Merchants for Ask Penny (MAZ-298). A ledger has no merchant field: an expense's merchant is its
/// title under the search v1 normalization (`SearchText`), so "Café Lou" and "cafe  lou" are one
/// merchant. A port of apps/web/src/domain/merchants.ts, checked against
/// contracts/fixtures/merchants.json (`MerchantsTests`). Amounts are your shares in integer cents.
public enum Merchants {
    public struct Total: Hashable, Sendable {
        /// The normalized title every row of this merchant has.
        public let key: String
        /// The title of the merchant's newest row (the smallest id on the same day).
        public let name: String
        public let amount: Int64
        public let count: Int

        public init(key: String, name: String, amount: Int64, count: Int) {
            self.key = key
            self.name = name
            self.amount = amount
            self.count = count
        }
    }

    public static func key(_ title: String) -> String { SearchText.normalize(title) }

    /// Whether `title` is at `merchant`: its key holds the merchant's key as whole words ("Metro"
    /// matches "Metro Plus" and "The metro", not "Metronome"). An empty merchant matches nothing.
    public static func matches(_ title: String, merchant: String) -> Bool {
        let needle = key(merchant)
        guard !needle.isEmpty else { return false }
        return FoldedSearchIndex.contains(Array(" \(key(title)) ".utf16), Array(" \(needle) ".utf16))
    }

    /// Expenses dated from `from` to `to` (inclusive; nil is unbounded) grouped by merchant: the
    /// largest amount first, then the most expenses, then the key in code-unit order. Rows with an
    /// empty title, and rows that aren't expenses, are left out.
    public static func totals(
        _ entries: some Sequence<ReportEntry>, from: CalendarDate? = nil, to: CalendarDate? = nil
    ) -> [Total] {
        var groups: [String: MerchantGroup] = [:]
        var order: [String] = []
        for entry in entries where entry.kind == .expense {
            if let from, entry.date < from { continue }
            if let to, entry.date > to { continue }
            let key = key(entry.title)
            guard !key.isEmpty else { continue }
            guard var group = groups[key] else {
                groups[key] = MerchantGroup(
                    name: entry.title, amount: entry.share, count: 1, newest: (entry.date, entry.id))
                order.append(key)
                continue
            }
            group.amount += entry.share
            group.count += 1
            if entry.date > group.newest.date
                || (entry.date == group.newest.date && JavaScriptText.ordinalLess(entry.id, group.newest.id))
            {
                group.newest = (entry.date, entry.id)
                group.name = entry.title
            }
            groups[key] = group
        }
        return order.compactMap { key in
            groups[key].map { Total(key: key, name: $0.name, amount: $0.amount, count: $0.count) }
        }
        .sorted {
            if $0.amount != $1.amount { return $0.amount > $1.amount }
            if $0.count != $1.count { return $0.count > $1.count }
            return JavaScriptText.ordinalLess($0.key, $1.key)
        }
    }
}

/// One merchant while `Merchants.totals` adds it up.
private struct MerchantGroup {
    var name: String
    var amount: Int64
    var count: Int
    var newest: (date: CalendarDate, id: String)
}
