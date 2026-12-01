import Foundation
import PennyDomain

/// One captured purchase in its owner's Inbox (contract 2.5.0, MAZ-291). `merchant` and `card`
/// are untrusted text from Wallet: they are shown as plain text only, never as Markdown or HTML.
/// `amount` is in minor units of `currency`; times are Unix milliseconds.
public struct WirePurchaseInboxItem: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var merchant: String
    public var amount: Int64
    public var currency: String
    public var card: String?
    public var capturedAt: Int64
    public var createdAt: Int64
    /// `to_review` or `done`.
    public var status: String
    /// `added`, `attached` or `discarded` once done.
    public var outcome: String?
    public var entryId: String?
    public var householdId: String?
    public var resolvedAt: Int64?
    /// Every report of this purchase, oldest first (contract 2.9.0, MAZ-297); nil from an older
    /// server. More than one when Penny merged the same purchase from two sources.
    public var sources: [WirePurchaseSource]?

    public init(
        id: String, merchant: String, amount: Int64, currency: String, card: String?, capturedAt: Int64,
        createdAt: Int64, status: String = "to_review", outcome: String? = nil, entryId: String? = nil,
        householdId: String? = nil, resolvedAt: Int64? = nil, sources: [WirePurchaseSource]? = nil
    ) {
        self.id = id
        self.merchant = merchant
        self.amount = amount
        self.currency = currency
        self.card = card
        self.capturedAt = capturedAt
        self.createdAt = createdAt
        self.status = status
        self.outcome = outcome
        self.entryId = entryId
        self.householdId = householdId
        self.resolvedAt = resolvedAt
        self.sources = sources
    }

    public var isDone: Bool { status == "done" }
}

public struct WirePurchaseInboxPage: Codable, Equatable, Sendable {
    public var items: [WirePurchaseInboxItem]
    /// Pass as `before` for the next page.
    public var next: String?

    public init(items: [WirePurchaseInboxItem], next: String?) {
        self.items = items
        self.next = next
    }
}

/// `POST /api/purchase-inbox`: one capture, uploaded from this device's queue. The same
/// `idempotencyKey` again answers 200 with the stored item, so a retry never adds a second one.
public struct WirePurchaseCapture: Codable, Equatable, Hashable, Sendable {
    public var idempotencyKey: String
    public var merchant: String
    public var amount: Int64
    public var currency: String
    public var card: String?
    public var capturedAt: Int64
    /// Where it came from (contract 2.9.0); nil for an Apple Pay tap, as before 2.9.0.
    public var source: PurchaseSourceKind?
    /// The other app's name, only with `source` `other`.
    public var sourceApp: String?

    public init(
        idempotencyKey: String, merchant: String, amount: Int64, currency: String, card: String?, capturedAt: Int64,
        source: PurchaseSourceKind? = nil, sourceApp: String? = nil
    ) {
        self.idempotencyKey = idempotencyKey
        self.merchant = merchant
        self.amount = amount
        self.currency = currency
        self.card = card
        self.capturedAt = capturedAt
        self.source = source == .applePay ? nil : source
        self.sourceApp = source == .other ? sourceApp : nil
    }
}

/// `POST /api/purchase-inbox/{id}/split` (contract 2.9.0): one item per source, the original first.
public struct WirePurchaseSplit: Codable, Equatable, Sendable {
    public var items: [WirePurchaseInboxItem]

    public init(items: [WirePurchaseInboxItem]) {
        self.items = items
    }
}

/// How a purchase left To review.
public enum PurchaseOutcome: String, Codable, Sendable {
    case added, attached, discarded
}

public struct WirePurchaseResolution: Codable, Equatable, Sendable {
    public var outcome: PurchaseOutcome
    public var entryId: String?
    public var householdId: String?

    public init(outcome: PurchaseOutcome, entryId: String? = nil, householdId: String? = nil) {
        self.outcome = outcome
        self.entryId = entryId
        self.householdId = householdId
    }
}

/// A Wallet card name and the personal account its purchases are added to.
public struct WireCardAccount: Codable, Equatable, Hashable, Sendable {
    public var card: String
    public var accountId: String

    public init(card: String, accountId: String) {
        self.card = card
        self.accountId = accountId
    }
}

public struct WireCardAccounts: Codable, Equatable, Sendable {
    public var cards: [WireCardAccount]

    public init(cards: [WireCardAccount]) {
        self.cards = cards
    }
}

/// The purchase Inbox filters the API takes.
public enum PurchaseInboxFilter: String, CaseIterable, Hashable, Sendable {
    case toReview = "to_review"
    case done
}

/// Captured purchases in the Inbox (contract 2.5.0, MAZ-291). A server before 2.5.0 answers 404.
extension APIClient {
    /// The most cards the mapping holds, and the longest card name.
    public static let maxCards = 50
    public static let maxCardName = 50
    public static let maxMerchant = 100

    /// Stores one capture. 201 for a new one, 200 for a key already stored; 409
    /// `purchase_inbox.full` while 1,000 purchases wait.
    public func capturePurchase(_ capture: WirePurchaseCapture) async throws -> WirePurchaseInboxItem {
        guard PurchaseCaptureRules.isValidKey(capture.idempotencyKey) else {
            throw APIError.invalidRequest(.invalidField("idempotencyKey"))
        }
        return try await json(.post, "/api/purchase-inbox", body: capture)
    }

    /// One page, newest capture first.
    public func purchaseInbox(_ filter: PurchaseInboxFilter = .toReview, before: String? = nil) async throws
        -> WirePurchaseInboxPage
    {
        var query = [URLQueryItem(name: "status", value: filter.rawValue)]
        if let before {
            guard !before.isEmpty, before.utf16.count <= 100 else {
                throw APIError.invalidRequest(.invalidField("before"))
            }
            query.append(URLQueryItem(name: "before", value: before))
        }
        return try await json(.get, "/api/purchase-inbox", query: query)
    }

    /// Records how the purchase left To review. The entry itself is saved first, with the normal
    /// ledger or shared expense save.
    public func resolvePurchase(id: String, _ resolution: WirePurchaseResolution) async throws
        -> WirePurchaseInboxItem
    {
        try await json(.post, "/api/purchase-inbox/\(try Self.segment(id, field: "id"))/resolve", body: resolution)
    }

    /// Back to To review (Undo).
    public func reopenPurchase(id: String) async throws -> WirePurchaseInboxItem {
        try await json(.post, "/api/purchase-inbox/\(try Self.segment(id, field: "id"))/reopen")
    }

    /// Split into two (MAZ-297): turns a merged purchase back into one per source. Only for To
    /// review; the parts never merge again.
    public func splitPurchase(id: String) async throws -> WirePurchaseSplit {
        try await json(.post, "/api/purchase-inbox/\(try Self.segment(id, field: "id"))/split")
    }

    public func purchaseCards() async throws -> WireCardAccounts {
        try await json(.get, "/api/purchase-inbox/cards")
    }

    /// Replaces the whole mapping.
    public func replacePurchaseCards(_ cards: [WireCardAccount]) async throws -> WireCardAccounts {
        guard cards.count <= Self.maxCards,
            cards.allSatisfy({ !$0.card.isEmpty && $0.card.count <= Self.maxCardName && !$0.accountId.isEmpty }),
            Set(cards.map { $0.card.lowercased() }).count == cards.count
        else { throw APIError.invalidRequest(.invalidField("cards")) }
        return try await json(.put, "/api/purchase-inbox/cards", body: WireCardAccounts(cards: cards))
    }
}
