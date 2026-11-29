import Foundation
import PennyDomain
import Synchronization
import Testing

@testable import PennyData

/// Capture purchase as the Wallet Transaction automation runs it (MAZ-291): the Amount as text
/// with its currency, a merchant or card that may be empty, a cold background launch, and the
/// refusals Settings › Shortcuts shows because the automation itself says nothing. Made-up
/// merchants and `.test` addresses only.
@Suite("Capture purchase from the automation")
@MainActor
struct CaptureAutomationTests {
    /// 2026-11-08 12:00 UTC.
    nonisolated static let noon: Int64 = 1_794_139_200_000
    nonisolated static var noonDate: Date { Date(timeIntervalSince1970: Double(noon) / 1000) }

    // MARK: Reading the amount

    @Test(
        "whenTheAutomationGivesItsAmountText_CaptureAmountText_ShouldReadTheAmountAndCurrency",
        arguments: [
            // US and Canadian English: the symbol first, "." for decimals.
            ("$12.34", ["CAD"], "12.34", "CAD"),
            ("$12.34", ["EUR", "USD"], "12.34", "USD"),
            ("$12.34", [], "12.34", "USD"),
            ("CA$12.34", ["USD"], "12.34", "CAD"),
            ("US$1,234.50", ["CAD"], "1234.5", "USD"),
            // French, German and Spanish: the symbol after, "," for decimals, spaces or "." group.
            ("12,34 €", ["CAD"], "12.34", "EUR"),
            ("1.234,56 €", [], "1234.56", "EUR"),
            ("1\u{202F}234,56\u{00A0}€", [], "1234.56", "EUR"),
            ("12,34\u{00A0}$", ["CAD"], "12.34", "CAD"),
            // Swedish, Swiss, Japanese, British.
            ("1 234,56 kr", ["SEK"], "1234.56", "SEK"),
            ("1 234,56 kr", ["CAD", "NOK"], "1234.56", "NOK"),
            ("CHF 1'234.50", [], "1234.5", "CHF"),
            ("¥1,200", [], "1200", "JPY"),
            ("£5", ["CAD"], "5", "GBP"),
            // A code instead of a symbol (a purchase abroad), in either case.
            ("ARS 23,400.00", ["CAD"], "23400", "ARS"),
            ("eur 7,50", [], "7.5", "EUR"),
            ("BHD 1,234", [], "1.234", "BHD"),
            // A bare number reads as the preferred currency.
            ("12.34", ["CAD"], "12.34", "CAD"),
            ("0.99", [], "0.99", "USD"),
            // A refund keeps its sign; the capture refuses it.
            ("-$5.00", ["CAD"], "-5", "CAD"),
            ("($5.00)", ["CAD"], "-5", "CAD"),
        ])
    func readsAmounts(text: String, preferred: [String], amount: String, currency: String) throws {
        let parsed = try #require(CaptureAmountText.parse(text, preferred: preferred))
        #expect(parsed.amount == Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")))
        #expect(parsed.currency == currency)
    }

    @Test(
        "whenTheTextIsNotAnAmount_CaptureAmountText_ShouldReadNothing",
        arguments: ["", "   ", "$", "€", "twelve dollars", "12.34 dollars", "Mill St. Coffee"])
    func readsNothing(text: String) {
        #expect(CaptureAmountText.parse(text, preferred: ["CAD"]) == nil)
    }

    // MARK: Capturing

    /// What the actions reported, in order.
    final class Reports: Sendable {
        private let list = Mutex<[CaptureReport]>([])
        func append(_ report: CaptureReport) { list.withLock { $0.append(report) } }
        var all: [CaptureReport] { list.withLock { $0 } }
    }

    private struct Setup {
        let actions: ShortcutActions
        let store: ShortcutsStore
    }

    private func setup(
        _ account: ShortcutAccount = .signedIn(Offline.scope()), directory: URL = Offline.directory(),
        ledger: PennyDomain.Ledger? = Offline.ledger(), problems: CaptureProblemLog = .none,
        accountDelay: Duration = .zero
    ) throws -> (Setup, Reports) {
        let files = LedgerFileStore(directory: directory)
        if let ledger {
            try files.save(
                LocalLedgerSnapshot(base: ledger, local: ledger, baseRevision: 1, lastSyncedAt: nil),
                for: Offline.scope())
        }
        let store = ShortcutsStore(files: files, now: { Self.noonDate }, problems: problems)
        let ledgers = OfflineLedgerStore(files: files, today: TestCalendar("2026-11-08").today)
        let reports = Reports()
        let actions = ShortcutActions(
            account: {
                // A background launch restores the saved session first.
                if accountDelay > .zero { try? await Task.sleep(for: accountDelay) }
                return account
            }, ledgers: ledgers, shortcuts: store, now: { Self.noonDate },
            reported: { report in
                reports.append(report)
                problems.record(report, at: Self.noonDate)
            })
        return (Setup(actions: actions, store: store), reports)
    }

    @Test(
        "whenTheAutomationRunsWithARealisticPayload_Capture_ShouldKeepADraft",
        arguments: [
            // merchant, amount, card, region → amount in minor units, currency, merchant, card
            ("Mill St. Coffee", "$6.75", "Visa ··4412", "CA", 675, "CAD", "Mill St. Coffee", "Visa ··4412"),
            ("Boulangerie Paul", "12,34 €", "Visa ··4412", "FR", 1234, "EUR", "Boulangerie Paul", "Visa ··4412"),
            ("Kiosk", "1.234,56 €", "Amex ··1008", "DE", 123_456, "EUR", "Kiosk", "Amex ··1008"),
            ("Konbini", "¥1,200", "Visa ··4412", "JP", 1200, "JPY", "Konbini", "Visa ··4412"),
            ("Café Tortoni", "ARS 23,400.00", "Visa ··4412", "CA", 2_340_000, "ARS", "Café Tortoni", "Visa ··4412"),
            // An empty merchant or card: the draft still saves.
            ("", "$18.40", "Mastercard ··7781", "CA", 1840, "CAD", "Apple Pay", "Mastercard ··7781"),
            ("Esso", "$62.30", "", "CA", 6230, "CAD", "Esso", nil),
            ("   ", "CA$3.10", "  ", "US", 310, "CAD", "Apple Pay", nil),
        ] as [(String, String, String, String, Int64, String, String, String?)])
    func capturesPayloads(
        merchant: String, text: String, card: String, region: String, minor: Int64, currency: String,
        keptMerchant: String, keptCard: String?
    ) async throws {
        let (setup, reports) = try setup()
        let regionCurrency = Locale(identifier: "en_\(region)").currency?.identifier
        let kept = try await setup.actions.capture(
            merchant: merchant, amountText: text, card: card, regionCurrency: regionCurrency)
        #expect(kept.amount == minor)
        #expect(kept.currency == currency)
        #expect(kept.merchant == keptMerchant)
        #expect(kept.card == keptCard)
        #expect(kept.capturedAt == Self.noon)
        #expect(await setup.store.queued(for: Offline.scope()) == [kept])
        #expect(reports.all == [.saved])
    }

    @Test("whenTheMerchantAndCardAreMissing_Capture_ShouldStillKeepADraft")
    func capturesWithoutMerchantOrCard() async throws {
        let (setup, _) = try setup()
        let kept = try await setup.actions.capture(
            merchant: nil, amountText: "$9.99", card: nil, regionCurrency: "USD")
        // The ledger is in CAD, so a bare "$" is the ledger's dollar.
        #expect(kept.currency == "CAD")
        #expect(kept.merchant == "Apple Pay")
        #expect(kept.card == nil)
    }

    @Test("whenTheLedgerIsNotOnTheDeviceYet_Capture_ShouldReadADollarAsTheRegionsCurrency")
    func regionCurrency() async throws {
        let (setup, _) = try setup(ledger: nil)
        let kept = try await setup.actions.capture(
            merchant: "Steam", amountText: "$34.99", card: "Amex ··1008", regionCurrency: "USD")
        #expect(kept.currency == "USD")
        #expect(kept.amount == 3499)
    }

    @Test("whenTheAmountCantBeUsed_Capture_ShouldRefuseReportAndKeepNothing")
    func refusesAmounts() async throws {
        let suite = "penny-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let problems = CaptureProblemLog(suiteName: suite)
        let (setup, reports) = try setup(problems: problems)
        for (text, refusal) in [
            (String?.none, ShortcutRefusal.unreadableAmount), ("", .unreadableAmount), ("abc", .unreadableAmount),
            ("$0.00", .notPositive), ("-$5.00", .notPositive),
        ] {
            await #expect(throws: refusal) {
                try await setup.actions.capture(
                    merchant: "Esso", amountText: text, card: "Visa", regionCurrency: "CAD")
            }
        }
        #expect(await setup.store.queued(for: Offline.scope()).isEmpty)
        #expect(reports.all.count == 5)
        #expect(!reports.all.contains(.saved))
        // Settings › Shortcuts shows the newest, with the refusal's words.
        #expect(
            Set(problems.unresolved.map(\.message)) == [
                ShortcutRefusal.unreadableAmount.dialog, ShortcutRefusal.notPositive.dialog,
            ])
        #expect(problems.unresolved.count == 5)
        #expect(
            ShortcutRefusal.unreadableAmount.dialog == "Penny couldn't read the purchase's amount. Nothing was added.")
    }

    @Test("whenTheAutomationRunsSignedOutOrInTheDemo_Capture_ShouldReportTheRefusal")
    func refusesAccounts() async throws {
        for (account, refusal) in [
            (ShortcutAccount.signedOut, ShortcutRefusal.signedOut), (.demo, .demo), (.locked, .lockedStorage),
        ] {
            let suite = "penny-tests-\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let problems = CaptureProblemLog(suiteName: suite)
            let (setup, reports) = try setup(account, problems: problems)
            await #expect(throws: refusal) {
                try await setup.actions.capture(
                    merchant: "Esso", amountText: "$62.30", card: "Visa", regionCurrency: "CAD")
            }
            #expect(reports.all == [.refused(refusal)])
            #expect(problems.unresolved.map(\.message) == [refusal.dialog])
            #expect(await setup.store.queued(for: Offline.scope()).isEmpty)
        }
    }

    @Test("whenALaterCaptureIsKept_ProblemLog_ShouldStopShowingTheEarlierProblem")
    func problemsResolve() async throws {
        let suite = "penny-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let problems = CaptureProblemLog(suiteName: suite)
        problems.record(.refused(.signedOut), at: Self.noonDate)
        #expect(problems.unresolved.count == 1)
        problems.record(.saved, at: Self.noonDate.addingTimeInterval(60))
        #expect(problems.unresolved.isEmpty)
        problems.record(.refused(.unreadableAmount), at: Self.noonDate.addingTimeInterval(120))
        #expect(problems.unresolved.map(\.message) == [ShortcutRefusal.unreadableAmount.dialog])
        for minute in 3..<12 {
            problems.record(.refused(.demo), at: Self.noonDate.addingTimeInterval(60 * Double(minute)))
        }
        #expect(problems.unresolved.count == CaptureProblemLog.limit)
        // The disabled log keeps nothing.
        CaptureProblemLog.none.record(.refused(.demo), at: Self.noonDate)
        #expect(CaptureProblemLog.none.unresolved.isEmpty)
    }

    // MARK: A cold background launch

    @Test("whenTheAutomationLaunchesPennyInTheBackground_Capture_ShouldUploadOnTheNextSyncAndShowInTheInbox")
    func coldLaunch() async throws {
        let directory = Offline.directory()
        let scope = Offline.scope()
        // The automation's process: nothing restored yet, so the account answers after the saved
        // session is read; no window, no Inbox model, no sync.
        let kept: CapturedPurchase
        do {
            let (launch, _) = try setup(directory: directory, accountDelay: .milliseconds(50))
            kept = try await launch.actions.capture(
                merchant: "Corner Bakery", amountText: "CA$12.50", card: "Visa ··4412", regionCurrency: "CAD")
        }
        // Opening Penny later is a new process: new stores over the same files.
        let files = LedgerFileStore(directory: directory)
        let store = ShortcutsStore(files: files, now: { Self.noonDate })
        let offline = PurchaseInboxModel(
            service: FakePurchaseService(), store: store, scope: scope, available: { false })
        await offline.reloadLocal()
        #expect(offline.toReview.map(\.id) == ["local:\(kept.idempotencyKey)"])
        #expect(offline.toReview.first?.amount == 1250)
        #expect(offline.toReview.first?.currency == "CAD")

        // The next sync uploads it with the same key, and the Inbox lists the server's item.
        let service = FakePurchaseService()
        let model = PurchaseInboxModel(service: service, store: store, scope: scope)
        await model.reloadLocal()
        await model.refresh()
        #expect(service.sent.withLock { $0 }.map(\.idempotencyKey) == [kept.idempotencyKey])
        #expect(await store.queued(for: scope).isEmpty)
        #expect(model.toReview.map(\.id) == ["srv-\(kept.idempotencyKey)"])
        #expect(model.toReview.first?.merchant == "Corner Bakery")
    }

    @Test("whenTheServerRefusesACapture_Upload_ShouldTellSettings")
    func refusedOnUpload() async throws {
        let suite = "penny-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let problems = CaptureProblemLog(suiteName: suite)
        let (setup, _) = try setup(problems: problems)
        let kept = try await setup.actions.capture(
            merchant: "Esso", amountText: "$62.30", card: nil, regionCurrency: "CAD")
        #expect(problems.unresolved.isEmpty)
        let service = FakePurchaseService()
        service.failures.withLock {
            $0 = [kept.idempotencyKey: .badRequest(message: nil, code: .purchaseInboxInvalidCapture)]
        }
        let result = await setup.store.upload(for: Offline.scope(), using: service)
        #expect(result.dropped == 1)
        #expect(problems.unresolved.map(\.message) == [ShortcutsStore.refusedOnUpload])
        // Settings › Shortcuts reads it through the Inbox model.
        let model = PurchaseInboxModel(service: service, store: setup.store, scope: Offline.scope())
        await model.reloadLocal()
        #expect(model.captureProblem?.message == ShortcutsStore.refusedOnUpload)
    }
}
