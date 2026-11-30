import Foundation
import PennyDomain
import Synchronization
import Testing

@testable import PennyData

/// Capture from notification (MAZ-297): iOS 27's "When I receive a notification from [App]"
/// automation hands Penny the notification's Title, Subtitle and Body. The samples have the shape
/// of the owner's real Wallet and Wealthsimple notifications, with made-up merchants and amounts
/// only.
@Suite("Capture from notification")
@MainActor
struct NotificationCaptureTests {
    /// 2026-11-08 12:00 UTC.
    nonisolated static let noon: Int64 = 1_794_139_200_000
    nonisolated static var noonDate: Date { Date(timeIntervalSince1970: Double(noon) / 1000) }
    static let cad = ["CAD"]

    private static func read(
        _ title: String?, _ subtitle: String?, _ body: String?, _ source: NotificationSource, app: String? = nil
    ) -> NotificationReading {
        NotificationCaptureRules.read(
            ReceivedNotification(title: title, subtitle: subtitle, body: body), from: source, app: app,
            preferred: cad, locale: Locale(identifier: "en_CA"))
    }

    // MARK: Rules per source

    @Test("whenWalletNotifiesOfAPurchase_NotificationRules_ShouldReadCardMerchantAndAmount")
    func wallet() {
        #expect(
            Self.read("Sample Card", "Sample Cafe", "$12.34", .wallet)
                == .purchase(
                    merchant: "Sample Cafe", amount: Decimal(string: "12.34")!, currency: "CAD", card: "Sample Card"))
    }

    @Test("whenWealthsimpleNotifiesOfAPurchase_NotificationRules_ShouldReadTheMerchantInItsDisplayCasing")
    func wealthsimple() {
        #expect(
            Self.read("SAMPLE CAFE", nil, "You spent $12.34 with your credit card.", .wealthsimple)
                == .purchase(
                    merchant: "Sample Cafe", amount: Decimal(string: "12.34")!, currency: "CAD",
                    card: NotificationCaptureRules.wealthsimpleCard))
        #expect(NotificationCaptureRules.wealthsimpleCard == "Wealthsimple credit card")
    }

    @Test(
        "whenAnotherAppNotifiesOfAPurchase_NotificationRules_ShouldUseTheGeneralRules",
        arguments: [
            // title, subtitle, body → merchant, minor amount
            ("Northside Books", nil, "A charge of $23.50 was made on your card.", "Northside Books", "23.50"),
            // No amount in the body: the subtitle's.
            ("Northside Books", "$23.50 at a store", "New purchase on your card", "Northside Books", "23.50"),
            // No title: the merchant is the subtitle.
            (nil, "Corner Market", "Card ending 1008 charged $41.07", "Corner Market", "41.07"),
        ] as [(String?, String?, String, String, String)])
    func other(title: String?, subtitle: String?, body: String, merchant: String, amount: String) {
        #expect(
            Self.read(title, subtitle, body, .other, app: "Amex")
                == .purchase(merchant: merchant, amount: Decimal(string: amount)!, currency: "CAD", card: "Amex"))
    }

    @Test(
        "whenANotificationIsntAPurchase_NotificationRules_ShouldSkipItWithItsReason",
        arguments: [
            (
                "SAMPLE BOOKSHOP", nil, "You got a refund of $18.00 on your credit card.",
                NotificationSource.wealthsimple,
                NotificationSkipReason.refund
            ),
            ("Sample Card", "Corner Market", "Declined · $41.07", .wallet, .declined),
            ("Payment received", nil, "Thank you. We received your payment of $250.00.", .other, .payment),
            ("Sample Bank", nil, "A deposit of $500.00 was made to your account.", .other, .payment),
            ("Your statement is ready", nil, "Sign in to see this month's statement.", .other, .noAmount),
            ("Your statement is ready", nil, "Your balance is $120.00.", .other, .notPurchase),
            ("Sample Card", "Sample Cafe", "", .wallet, .noAmount),
            ("Sample Card", "Sample Cafe", "-$12.34", .wallet, .refund),
        ] as [(String?, String?, String, NotificationSource, NotificationSkipReason)])
    func skips(
        title: String?, subtitle: String?, body: String, source: NotificationSource, reason: NotificationSkipReason
    ) {
        #expect(Self.read(title, subtitle, body, source, app: "Amex") == .skip(reason))
    }

    @Test("whenAMerchantIsWrittenInCapitals_DisplayMerchant_ShouldUseTitleCaseAndKeepOtherSpellings")
    func merchantCasing() {
        #expect(NotificationCaptureRules.displayMerchant("SAMPLE CAFE") == "Sample Cafe")
        #expect(NotificationCaptureRules.displayMerchant(" Sample Cafe ") == "Sample Cafe")
        #expect(NotificationCaptureRules.displayMerchant("IKEA") == "Ikea")
        #expect(NotificationCaptureRules.displayMerchant("eBay") == "eBay")
    }

    @Test("whenTheSameNotificationIsKeyed_NotificationKey_ShouldBeStableValidAndDifferAcrossTime")
    func keys() {
        let text = ReceivedNotification(title: "Sample Card", subtitle: "Sample Cafe", body: "$12.34")
        let key = NotificationCaptureRules.key(text, from: .wallet, app: nil, at: Self.noon)
        #expect(key == NotificationCaptureRules.key(text, from: .wallet, app: nil, at: Self.noon))
        #expect(key.hasPrefix("ios:n:"))
        #expect(PurchaseCaptureRules.isValidKey(key))
        #expect(key != NotificationCaptureRules.key(text, from: .wallet, app: nil, at: Self.noon + 3_600_000))
        #expect(key != NotificationCaptureRules.key(text, from: .wealthsimple, app: nil, at: Self.noon))
    }

    // MARK: The action

    final class Reports: Sendable {
        private let list = Mutex<[CaptureReport]>([])
        func append(_ report: CaptureReport) { list.withLock { $0.append(report) } }
        var all: [CaptureReport] { list.withLock { $0 } }
    }

    final class Clock: Sendable {
        private let value = Mutex<Date>(NotificationCaptureTests.noonDate)
        var now: Date { value.withLock { $0 } }
        func advance(_ seconds: TimeInterval) { value.withLock { $0 = $0.addingTimeInterval(seconds) } }
    }

    private struct Setup {
        let actions: ShortcutActions
        let store: ShortcutsStore
        let log: NotificationCaptureLog
        let reports: Reports
        let clock: Clock
    }

    private func setup(_ account: ShortcutAccount = .signedIn(Offline.scope())) throws -> Setup {
        let files = LedgerFileStore(directory: Offline.directory())
        let ledger = Offline.ledger()
        try files.save(
            LocalLedgerSnapshot(base: ledger, local: ledger, baseRevision: 1, lastSyncedAt: nil), for: Offline.scope())
        let suite = "penny-tests-\(UUID().uuidString)"
        let log = NotificationCaptureLog(suiteName: suite)
        let clock = Clock()
        let store = ShortcutsStore(files: files, now: { clock.now }, notifications: log)
        let reports = Reports()
        let actions = ShortcutActions(
            account: { account }, ledgers: OfflineLedgerStore(files: files, today: TestCalendar("2026-11-08").today),
            shortcuts: store, now: { clock.now }, reported: { reports.append($0) })
        return Setup(actions: actions, store: store, log: log, reports: reports, clock: clock)
    }

    private func capture(
        _ setup: Setup, _ title: String?, _ subtitle: String?, _ body: String?, _ source: NotificationSource,
        app: String? = nil
    ) async throws -> ShortcutActions.NotificationOutcome {
        try await setup.actions.captureNotification(
            title: title, subtitle: subtitle, body: body, source: source, app: app, regionCurrency: "CAD",
            locale: Locale(identifier: "en_CA"))
    }

    @Test("whenWalletNotifies_CaptureFromNotification_ShouldKeepADraftWithItsSourceAndTextOnTheDevice")
    func capturesWallet() async throws {
        let setup = try setup()
        let outcome = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        guard case .captured(let kept) = outcome else { Issue.record("Expected a capture, got \(outcome)"); return }
        #expect(kept.merchant == "Sample Cafe")
        #expect(kept.amount == 1234)
        #expect(kept.currency == "CAD")
        #expect(kept.card == "Sample Card")
        #expect(kept.source == .wallet)
        #expect(kept.idempotencyKey.hasPrefix("ios:n:"))
        #expect(kept.upload.source == .wallet)
        #expect(await setup.store.queued(for: Offline.scope()) == [kept])
        #expect(setup.reports.all == [.saved])
        #expect(
            setup.log.text(forKey: kept.idempotencyKey, now: setup.clock.now)
                == ReceivedNotification(title: "Sample Card", subtitle: "Sample Cafe", body: "$12.34"))
        #expect(setup.log.lastCapture(.wallet, now: setup.clock.now) == setup.clock.now)
    }

    @Test("whenTheSameNotificationRunsTheAutomationTwice_CaptureFromNotification_ShouldKeepItOnce")
    func idempotent() async throws {
        let setup = try setup()
        let first = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        setup.clock.advance(5)
        let second = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        #expect(first == second)
        #expect(await setup.store.queued(for: Offline.scope()).count == 1)
    }

    @Test("whenANotificationIsntAPurchase_CaptureFromNotification_ShouldKeepNothingAndRecordTheSkip")
    func recordsSkips() async throws {
        let setup = try setup()
        let outcome = try await capture(
            setup, "SAMPLE BOOKSHOP", nil, "You got a refund of $18.00 on your credit card.", .wealthsimple)
        #expect(outcome == .skipped(.refund))
        #expect(await setup.store.queued(for: Offline.scope()).isEmpty)
        let skipped = try #require(setup.log.skippedList(now: setup.clock.now).first)
        #expect(skipped.reason == .refund)
        #expect(skipped.sourceName == "Wealthsimple")
        #expect(skipped.received.body == "You got a refund of $18.00 on your credit card.")
        setup.log.clearSkipped(now: setup.clock.now)
        #expect(setup.log.skippedList(now: setup.clock.now).isEmpty)
    }

    @Test("whenSignedOut_CaptureFromNotification_ShouldRefuseAndKeepTheReceivedText")
    func refusesWithText() async throws {
        let setup = try setup(.signedOut)
        await #expect(throws: ShortcutRefusal.signedOut) {
            try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        }
        #expect(
            setup.reports.all == [
                .refused(
                    .signedOut,
                    received: CaptureInput(text: "Title: Sample Card · Subtitle: Sample Cafe · Body: $12.34"))
            ])
    }

    // MARK: Duplicates across sources

    @Test("whenWalletAndWealthsimpleReportTheSamePurchase_Inbox_ShouldShowOneMergedDraft")
    func mergesAcrossSources() async throws {
        let setup = try setup()
        _ = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        setup.clock.advance(60)
        _ = try await capture(setup, "SAMPLE CAFE", nil, "You spent $12.34 with your credit card.", .wealthsimple)
        // Two reports wait to upload: the server merges them for good.
        #expect(await setup.store.queued(for: Offline.scope()).count == 2)
        let model = PurchaseInboxModel(service: nil, store: setup.store, scope: Offline.scope())
        await model.reloadLocal()
        let list = model.toReview
        #expect(list.count == 1)
        let merged = try #require(list.first)
        #expect(merged.merchant == "Sample Cafe")
        #expect(merged.card == "Sample Card")
        #expect(PurchaseSources.sources(of: merged).map(\.source) == [.wallet, .wealthsimple])
    }

    @Test("whenTheSameSourceReportsTwoPurchasesOfTheSameAmount_Inbox_ShouldKeepThemApart")
    func sameSourceNeverMerges() async throws {
        let setup = try setup()
        _ = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        setup.clock.advance(180)
        _ = try await capture(setup, "Sample Card", "Sample Cafe", "$12.34", .wallet)
        let model = PurchaseInboxModel(service: nil, store: setup.store, scope: Offline.scope())
        await model.reloadLocal()
        #expect(model.toReview.count == 2)
    }

    private static func item(
        _ id: String, merchant: String = "Sample Cafe", amount: Int64 = 1234, card: String? = "Sample Card",
        sources: [WirePurchaseSource]
    ) -> WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: id, merchant: merchant, amount: amount, currency: "CAD", card: card,
            capturedAt: sources.map(\.capturedAt).min() ?? noon, createdAt: noon, sources: sources)
    }

    private static func source(
        _ key: String, _ kind: PurchaseSourceKind, merchant: String = "Sample Cafe", card: String? = "Sample Card",
        at: Int64 = noon, app: String? = nil
    ) -> WirePurchaseSource {
        WirePurchaseSource(
            idempotencyKey: key, source: kind, sourceApp: app, merchant: merchant, card: card, capturedAt: at)
    }

    @Test("whenReportsDifferInAmountTimeOrState_PurchaseSources_ShouldOnlyMergeAClearMatch")
    func mergeRules() {
        let wallet = Self.item("a", sources: [Self.source("k1", .wallet)])
        let ws = Self.source(
            "k2", .wealthsimple, merchant: "SAMPLE CAFE", card: NotificationCaptureRules.wealthsimpleCard,
            at: Self.noon + 60_000)
        #expect(PurchaseSources.merges(ws, amount: 1234, currency: "CAD", into: wallet))
        #expect(!PurchaseSources.merges(ws, amount: 1235, currency: "CAD", into: wallet))
        #expect(!PurchaseSources.merges(ws, amount: 1234, currency: "USD", into: wallet))
        var late = ws
        late.capturedAt = Self.noon + PurchaseSources.mergeWindow + 1
        #expect(!PurchaseSources.merges(late, amount: 1234, currency: "CAD", into: wallet))
        var otherShop = ws
        otherShop.merchant = "Corner Market"
        #expect(!PurchaseSources.merges(otherShop, amount: 1234, currency: "CAD", into: wallet))
        var done = wallet
        done.status = "done"
        #expect(!PurchaseSources.merges(ws, amount: 1234, currency: "CAD", into: done))
        // Two other apps are two sources; the same other app twice is one.
        let amex = Self.item("b", sources: [Self.source("k3", .other, app: "Amex")])
        #expect(
            !PurchaseSources.merges(Self.source("k4", .other, app: "AMEX"), amount: 1234, currency: "CAD", into: amex))
        #expect(
            PurchaseSources.merges(Self.source("k5", .other, app: "Visa"), amount: 1234, currency: "CAD", into: amex))

        // The richest details: Wallet's card and the merchant not in capitals.
        let shouting = Self.item(
            "c", merchant: "SAMPLE CAFE", card: NotificationCaptureRules.wealthsimpleCard,
            sources: [
                Self.source(
                    "k6", .wealthsimple, merchant: "SAMPLE CAFE", card: NotificationCaptureRules.wealthsimpleCard)
            ])
        let merged = PurchaseSources.merged(shouting, with: Self.source("k7", .wallet, at: Self.noon - 60_000))
        #expect(merged.merchant == "Sample Cafe")
        #expect(merged.card == "Sample Card")
        #expect(merged.capturedAt == Self.noon - 60_000)
        #expect(merged.sources?.map(\.idempotencyKey) == ["k7", "k6"])
    }

    @Test("whenTheServerHasAPurchaseAndAnotherSourceWaitsOnTheDevice_Inbox_ShouldFoldItIn")
    func foldsLocalIntoServer() {
        let server = Self.item("srv", sources: [Self.source("k1", .wallet)])
        let local = CapturedPurchase(
            idempotencyKey: "k2", merchant: "Sample Cafe", amount: 1234, currency: "CAD",
            card: NotificationCaptureRules.wealthsimpleCard, capturedAt: Self.noon + 30_000, source: .wealthsimple)
        let tap = CapturedPurchase(
            idempotencyKey: "k3", merchant: "Mill St. Coffee", amount: 675, currency: "CAD", card: "Visa",
            capturedAt: Self.noon)
        let list = PurchaseSources.combined(server: [server], local: [local.item, tap.item])
        #expect(Set(list.map(\.id)) == ["srv", "local:k3"])
        #expect(list.first { $0.id == "srv" }?.sources?.count == 2)
        // An item from a server before 2.9.0 is one Apple Pay tap.
        let old = WirePurchaseInboxItem(
            id: "old", merchant: "Esso", amount: 6230, currency: "CAD", card: nil, capturedAt: Self.noon,
            createdAt: Self.noon)
        #expect(PurchaseSources.sources(of: old).map(\.source) == [.applePay])
    }

    @Test("whenAMergedPurchaseIsSplit_Model_ShouldListOneDraftPerSource")
    func split() async throws {
        let service = FakePurchaseService()
        let merged = Self.item(
            "srv-k1",
            sources: [
                Self.source("k1", .wallet),
                Self.source(
                    "k2", .wealthsimple, merchant: "SAMPLE CAFE", card: NotificationCaptureRules.wealthsimpleCard,
                    at: Self.noon + 60_000),
            ])
        service.items.withLock { $0[merged.id] = merged }
        let model = PurchaseInboxModel(service: service)
        await model.refresh(.toReview)
        #expect(model.toReview.count == 1)
        #expect(await model.split(merged) == nil)
        let list = model.toReview
        #expect(list.count == 2)
        #expect(Set(list.map(\.merchant)) == ["Sample Cafe", "SAMPLE CAFE"])
        #expect(list.allSatisfy { ($0.sources?.count ?? 0) == 1 })
    }

    @Test("whenTheServerAnswersWithSources_Wire_ShouldDecodeThemAndOlderItemsWithout")
    func decodesSources() throws {
        let json = """
            {"id":"a","merchant":"Sample Cafe","amount":1234,"currency":"CAD","card":"Sample Card",
            "capturedAt":1,"createdAt":1,"status":"to_review","outcome":null,"entryId":null,"householdId":null,
            "resolvedAt":null,"sources":[{"idempotencyKey":"k1","source":"wallet","sourceApp":null,
            "merchant":"Sample Cafe","card":"Sample Card","capturedAt":1}]}
            """
        let item = try JSONDecoder().decode(WirePurchaseInboxItem.self, from: Data(json.utf8))
        #expect(item.sources?.first?.source == .wallet)
        let capture = WirePurchaseCapture(
            idempotencyKey: "k", merchant: "M", amount: 1, currency: "CAD", card: nil, capturedAt: 1, source: .applePay)
        // A tap uploads as before 2.9.0, so an older server still takes it.
        let encoded = try #require(String(data: try JSONEncoder().encode(capture), encoding: .utf8))
        #expect(!encoded.contains("source"))
        let other = WirePurchaseCapture(
            idempotencyKey: "k", merchant: "M", amount: 1, currency: "CAD", card: nil, capturedAt: 1, source: .wallet,
            sourceApp: "Ignored")
        #expect(other.sourceApp == nil)
    }
}
