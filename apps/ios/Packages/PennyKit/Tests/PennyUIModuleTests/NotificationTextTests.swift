import Foundation
import PennyData
import PennyDomain
import Testing

@testable import PennyUI

/// The words of purchases captured from notifications (MAZ-297: `iphone-notification-inbox`,
/// `iphone-notification-merged`, `iphone-notification-settings`). Made-up merchants only.
@Suite("Notification capture text")
struct NotificationTextTests {
    /// 2026-11-08 12:00 UTC.
    static let noon: Int64 = 1_794_139_200_000

    static func source(
        _ key: String, _ kind: PurchaseSourceKind, merchant: String = "Sample Cafe", card: String? = "Sample Card",
        at: Int64 = noon
    ) -> WirePurchaseSource {
        WirePurchaseSource(idempotencyKey: key, source: kind, merchant: merchant, card: card, capturedAt: at)
    }

    static func item(_ sources: [WirePurchaseSource]?) -> WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: "p", merchant: "Sample Cafe", amount: 1234, currency: "CAD", card: "Sample Card", capturedAt: noon,
            createdAt: noon, sources: sources)
    }

    static var merged: WirePurchaseInboxItem {
        item([
            source("k1", .wallet),
            source("k2", .wealthsimple, merchant: "SAMPLE CAFE", card: "Wealthsimple credit card", at: noon + 60_000),
        ])
    }

    @Test("whenAnyPurchaseCameFromANotification_Inbox_ShouldShowEverySourceBadge")
    func showsSources() {
        #expect(!PurchaseSourceText.showsSources([Self.item(nil), Self.item([Self.source("k", .applePay)])]))
        #expect(PurchaseSourceText.showsSources([Self.item(nil), Self.item([Self.source("k", .wallet)])]))
        #expect(PurchaseSourceText.symbol(.wallet) == "bell")
        #expect(PurchaseSourceText.symbol(.applePay) == "creditcard")
        #expect(Self.source("k", .other).name == "Other app")
        var amex = Self.source("k", .other)
        amex.sourceApp = "Amex"
        #expect(amex.name == "Amex")
    }

    @Test("whenAPurchaseWasMerged_PurchaseSheet_ShouldSayWhereEachDetailCameFrom")
    func merged() {
        let item = Self.merged
        #expect(PurchaseSources.mergedText(2) == "Merged from 2 notifications")
        let sources = PurchaseSources.sources(of: item)
        #expect(PurchaseSourceText.role(sources[0], of: item) == "Card and merchant kept")
        #expect(PurchaseSourceText.role(sources[1], of: item) == "Same amount and merchant")
        let note = PurchaseSourceText.mergedNote(item, wide: false)
        #expect(
            note.hasPrefix("Same amount, same merchant and a minute apart, from two different apps, so Penny kept one.")
        )
        #expect(PurchaseSourceText.mergedNote(item, wide: true).contains(", with the card and merchant from Wallet."))
    }

    @Test("whenSourcesWereCaptured_ShortcutsSettings_ShouldSayWhenAndSummarizeSkips")
    func settings() {
        let now = Date(timeIntervalSince1970: Double(Self.noon) / 1000 + 3600)
        #expect(NotificationSettingsText.status(nil, now: now) == "Not set up")
        #expect(NotificationSettingsText.status(now, now: now).hasPrefix("Working · last purchase today, "))
        let text = ReceivedNotification(title: "T", subtitle: nil, body: "B")
        let skips = [NotificationSkipReason.refund, .declined, .payment, .noAmount].map {
            SkippedNotification(at: now, source: .other, app: "Amex", reason: $0, received: text)
        }
        let summary = NotificationSettingsText.skippedSummary(skips)
        #expect(summary.hasPrefix("A refund, a decline, a payment"))
        #expect(summary.hasSuffix("1 more"))
        #expect(NotificationSettingsText.skippedSummary([]) == "None")
        #expect(NotificationSettingsText.detail(.other, apps: ["Amex"]) == "Amex · general rules")
        #expect(NotificationSettingsText.appName(.other, apps: []) == nil)
        #expect(
            NotificationSample.of(.wallet, app: nil).fields.map(\.value) == ["Sample Card", "Sample Cafe", "$12.34"])
        #expect(NotificationSample.of(.other, app: "Amex").fields.last?.value == "Amex")
    }
}
