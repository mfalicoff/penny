import Foundation

/// Where a captured purchase came from (contract 2.9.0, MAZ-297): an Apple Pay tap (the
/// Transaction automation), or a purchase notification from Wallet, Wealthsimple or another app.
public enum PurchaseSourceKind: String, Codable, CaseIterable, Hashable, Sendable {
    case applePay = "apple_pay"
    case wallet
    case wealthsimple
    case other

    /// A notification, rather than a tap.
    public var isNotification: Bool { self != .applePay }
}

/// One report of a purchase, as the server keeps it on an Inbox item (contract 2.9.0). A merged
/// item has one per notification or tap; the received text itself never leaves the device.
public struct WirePurchaseSource: Codable, Equatable, Hashable, Sendable {
    public var idempotencyKey: String
    public var source: PurchaseSourceKind
    /// The other app's name ("Amex"); nil unless `source` is `other`.
    public var sourceApp: String?
    public var merchant: String
    public var card: String?
    public var capturedAt: Int64

    public init(
        idempotencyKey: String, source: PurchaseSourceKind, sourceApp: String? = nil, merchant: String,
        card: String?, capturedAt: Int64
    ) {
        self.idempotencyKey = idempotencyKey
        self.source = source
        self.sourceApp = sourceApp
        self.merchant = merchant
        self.card = card
        self.capturedAt = capturedAt
    }

    /// The badge's words: "Wallet", "Wealthsimple", "Amex", "Apple Pay".
    public var name: String { PurchaseSources.name(source, app: sourceApp) }

    /// Two reports from the same place: the same kind and, for another app, the same app.
    public func isSameSource(as other: WirePurchaseSource) -> Bool {
        source == other.source
            && (source != .other
                || (sourceApp ?? "").lowercased() == (other.sourceApp ?? "").lowercased())
    }
}

/// The words for a source, and the automatic merge of the same purchase reported by two
/// different sources (owner decision on MAZ-297). The server merges for good when the second
/// report uploads; the device applies the same rule to what it hasn't uploaded yet, so the
/// Inbox never shows the same purchase twice.
public enum PurchaseSources {
    /// Reports of the same purchase are at most this many milliseconds apart (the server's
    /// `PurchaseInboxService.MergeWindow`).
    public static let mergeWindow: Int64 = 600_000

    public static func name(_ source: PurchaseSourceKind, app: String?) -> String {
        switch source {
        case .applePay: "Apple Pay"
        case .wallet: "Wallet"
        case .wealthsimple: "Wealthsimple"
        case .other: app.flatMap { $0.isEmpty ? nil : $0 } ?? "Other app"
        }
    }

    /// The item's sources, oldest first; a server before 2.9.0 sends none, so the item itself is
    /// its one source (an Apple Pay tap, the only kind then).
    public static func sources(of item: WirePurchaseInboxItem) -> [WirePurchaseSource] {
        if let sources = item.sources, !sources.isEmpty { return sources.sorted { $0.capturedAt < $1.capturedAt } }
        return [
            WirePurchaseSource(
                idempotencyKey: item.id, source: .applePay, merchant: item.merchant, card: item.card,
                capturedAt: item.capturedAt)
        ]
    }

    /// Whether `source` reports the same purchase as `item`: the same amount and currency, the
    /// merchant equal ignoring case, within `mergeWindow` of one of its reports, and from a source
    /// the item doesn't have yet. The same source twice never merges: two real purchases of the
    /// same amount at the same place stay apart.
    public static func merges(
        _ source: WirePurchaseSource, amount: Int64, currency: String, into item: WirePurchaseInboxItem
    ) -> Bool {
        guard !item.isDone, item.amount == amount, item.currency == currency,
            item.merchant.trimmingCharacters(in: .whitespaces).lowercased()
                == source.merchant.trimmingCharacters(in: .whitespaces).lowercased()
        else { return false }
        let existing = sources(of: item)
        guard !existing.contains(where: { $0.isSameSource(as: source) }) else { return false }
        return existing.contains { abs($0.capturedAt - source.capturedAt) <= mergeWindow }
    }

    /// `item` with `source` added, keeping the richest details: a merchant written in capitals
    /// gives way to one that isn't ("SAMPLE CAFE" to "Sample Cafe"), and a Wallet or Apple Pay
    /// report's card wins, being the name Wallet shows and the card mapping uses.
    public static func merged(_ item: WirePurchaseInboxItem, with source: WirePurchaseSource)
        -> WirePurchaseInboxItem
    {
        var result = item
        result.sources = (sources(of: item) + [source]).sorted { $0.capturedAt < $1.capturedAt }
        if isShouting(item.merchant), !isShouting(source.merchant) { result.merchant = source.merchant }
        if let card = source.card, item.card == nil || source.source == .wallet || source.source == .applePay {
            result.card = card
        }
        result.capturedAt = min(item.capturedAt, source.capturedAt)
        return result
    }

    /// Every item, with the ones still on this device folded into the item they report, newest
    /// first. `local` are the items not uploaded yet.
    public static func combined(server: [WirePurchaseInboxItem], local: [WirePurchaseInboxItem])
        -> [WirePurchaseInboxItem]
    {
        var items = server
        for item in local.sorted(by: { $0.capturedAt < $1.capturedAt }) {
            let source = sources(of: item)[0]
            let candidates = items.indices.filter {
                merges(source, amount: item.amount, currency: item.currency, into: items[$0])
            }
            if let index = candidates.min(by: {
                distance(items[$0], source.capturedAt) < distance(items[$1], source.capturedAt)
            }) {
                items[index] = merged(items[index], with: source)
            } else {
                items.append(item)
            }
        }
        return items.sorted { $0.capturedAt > $1.capturedAt }
    }

    private static func distance(_ item: WirePurchaseInboxItem, _ at: Int64) -> Int64 {
        sources(of: item).map { abs($0.capturedAt - at) }.min() ?? .max
    }

    /// Letters, all of them capitals ("SAMPLE CAFE").
    public static func isShouting(_ text: String) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        return letters.count > 1 && letters.allSatisfy { CharacterSet.uppercaseLetters.contains($0) }
    }

    /// "Merged from 2 notifications" (a tap counts too).
    public static func mergedText(_ count: Int) -> String { "Merged from \(count) notifications" }
}
