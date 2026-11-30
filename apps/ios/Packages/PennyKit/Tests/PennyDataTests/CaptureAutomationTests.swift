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

    /// The forms a Transaction's Amount takes as text on a Canadian iPhone (the bug of 2026-11-30)
    /// and in the other languages Penny's people use: symbols or codes on either side, "$ CA" and
    /// "$US" as French writes them, no-break, narrow no-break and thin spaces, direction marks, a
    /// Unicode minus and parentheses.
    @Test(
        "whenTheAutomationGivesItsAmountInAnyLanguage_CaptureAmountText_ShouldReadTheAmountAndCurrency",
        arguments: [
            // en-CA: a bare "$" is the Canadian dollar on a CAD ledger.
            ("$12.34", ["CAD"], "en_CA", "12.34", "CAD"),
            ("CA$12.34", ["CAD"], "en_CA", "12.34", "CAD"),
            ("$12.34 CAD", ["CAD"], "en_CA", "12.34", "CAD"),
            ("US$5.00", ["CAD"], "en_CA", "5", "USD"),
            ("$1,234.56", ["CAD"], "en_CA", "1234.56", "CAD"),
            ("C$ 12.34", ["USD"], "en_CA", "12.34", "CAD"),
            ("\u{200E}$12.34\u{200E}", ["CAD"], "en_CA", "12.34", "CAD"),
            ("\u{2212}$12.34", ["CAD"], "en_CA", "-12.34", "CAD"),
            ("($12.34)", ["CAD"], "en_CA", "-12.34", "CAD"),
            ("12.34", ["CAD"], "en_CA", "12.34", "CAD"),
            // fr-CA: the symbol after, "," for decimals, no-break spaces group.
            ("12,34 $", ["CAD"], "fr_CA", "12.34", "CAD"),
            ("12,34\u{00A0}$", ["CAD"], "fr_CA", "12.34", "CAD"),
            ("1\u{00A0}234,56\u{00A0}$", ["CAD"], "fr_CA", "1234.56", "CAD"),
            ("1 234,56 $", ["CAD"], "fr_CA", "1234.56", "CAD"),
            ("12,34 $ CA", ["USD"], "fr_CA", "12.34", "CAD"),
            ("12,34\u{00A0}$\u{00A0}CA", ["USD"], "fr_CA", "12.34", "CAD"),
            ("5,00\u{00A0}$\u{00A0}US", ["CAD"], "fr_CA", "5", "USD"),
            ("-12,34\u{00A0}$", ["CAD"], "fr_CA", "-12.34", "CAD"),
            ("\u{2212}12,34\u{00A0}$", ["CAD"], "fr_CA", "-12.34", "CAD"),
            ("12,34", ["CAD"], "fr_CA", "12.34", "CAD"),
            // en-US: a Canadian card abroad.
            ("CA$12.34", ["USD"], "en_US", "12.34", "CAD"),
            ("$12.34", ["USD"], "en_US", "12.34", "USD"),
            ("$1,234.56", [], "en_US", "1234.56", "USD"),
            ("-$5.00", ["USD"], "en_US", "-5", "USD"),
            // fr-FR: narrow no-break spaces group, "$CA" after the number.
            ("12,34\u{00A0}$CA", ["EUR"], "fr_FR", "12.34", "CAD"),
            ("1\u{202F}234,56\u{00A0}$CA", ["EUR"], "fr_FR", "1234.56", "CAD"),
            ("1\u{202F}234,56\u{00A0}$US", ["EUR"], "fr_FR", "1234.56", "USD"),
            ("1\u{202F}234,56\u{00A0}€", ["CAD"], "fr_FR", "1234.56", "EUR"),
            ("12,34\u{2009}€", ["CAD"], "fr_FR", "12.34", "EUR"),
            // de-DE: "." groups, the symbol after.
            ("1.234,56\u{00A0}CA$", ["EUR"], "de_DE", "1234.56", "CAD"),
            ("1.234,56\u{00A0}€", ["CAD"], "de_DE", "1234.56", "EUR"),
            ("12,34 $", ["CAD"], "de_DE", "12.34", "CAD"),
            ("-1.234,56\u{00A0}€", [], "de_DE", "-1234.56", "EUR"),
            ("EUR 12,34", ["CAD"], "de_DE", "12.34", "EUR"),
            ("£5.00", ["CAD"], "en_CA", "5", "GBP"),
        ] as [(String, [String], String, String, String)])
    func readsEveryLanguage(text: String, preferred: [String], locale: String, amount: String, currency: String)
        throws
    {
        let parsed = try #require(
            CaptureAmountText.parse(text, preferred: preferred, locale: Locale(identifier: locale)))
        #expect(parsed.amount == Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")))
        #expect(parsed.currency == currency)
    }

    /// The iOS 27 notification automation passes a notification's Body: a wallet's is just the
    /// amount ("$12.34"); a bank app's is a sentence. Made-up amounts.
    @Test(
        "whenTheAmountIsANotificationsBody_CaptureAmountText_ShouldReadTheFirstAmountInIt",
        arguments: [
            ("$12.34", ["CAD"], "en_CA", "12.34", "CAD"),
            ("You spent $12.34 with your credit card.", ["CAD"], "en_CA", "12.34", "CAD"),
            ("You paid $12.34 at Café Olimpico", ["CAD"], "en_CA", "12.34", "CAD"),
            ("$12.34 with Apple Pay", ["CAD"], "en_CA", "12.34", "CAD"),
            ("Purchase of CA$12.34 approved", ["USD"], "en_US", "12.34", "CAD"),
            ("Visa 4412: $1,234.56 at Esso", ["CAD"], "en_CA", "1234.56", "CAD"),
            ("Card ··4412 · US$5.00 at a store", ["CAD"], "en_CA", "5", "USD"),
            ("Refund of ($12.34) to your card", ["CAD"], "en_CA", "-12.34", "CAD"),
            ("Achat de 12,34 $ chez Boulangerie", ["CAD"], "fr_CA", "12.34", "CAD"),
            ("Vous avez dépensé 1\u{00A0}234,56\u{00A0}$ avec votre carte.", ["CAD"], "fr_CA", "1234.56", "CAD"),
            ("Paiement de 5,00 $ US chez Amazon", ["CAD"], "fr_CA", "5", "USD"),
            ("Paiement de 12,34\u{00A0}€ chez Monoprix", ["CAD"], "fr_FR", "12.34", "EUR"),
            ("Zahlung über 1.234,56\u{00A0}€ bei Rewe", ["EUR"], "de_DE", "1234.56", "EUR"),
            ("Total 12.34 at Esso", ["CAD"], "en_CA", "12.34", "CAD"),
        ] as [(String, [String], String, String, String)])
    func readsSentences(text: String, preferred: [String], locale: String, amount: String, currency: String)
        throws
    {
        let parsed = try #require(
            CaptureAmountText.parse(text, preferred: preferred, locale: Locale(identifier: locale)))
        #expect(parsed.amount == Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")))
        #expect(parsed.currency == currency)
    }

    /// Whatever the system's own currency format writes, in each language and currency, reads back.
    @Test(
        "whenTheTextIsTheSystemsOwnCurrencyFormat_CaptureAmountText_ShouldReadItBack",
        arguments: ["en_CA", "fr_CA", "en_US", "fr_FR", "de_DE"])
    func readsSystemFormats(locale identifier: String) throws {
        let locale = Locale(identifier: identifier)
        for code in ["CAD", "USD", "EUR", "GBP"] {
            for value in ["0.99", "12.34", "1234.56", "1234567.8", "-12.34"] {
                let amount = try #require(Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")))
                let text = amount.formatted(.currency(code: code).locale(locale))
                // The ledger's currency is the region's, as on the iPhone that wrote the text.
                let preferred = [locale.currency?.identifier ?? "USD"]
                let parsed = CaptureAmountText.parse(text, preferred: preferred, locale: locale)
                #expect(parsed == .init(amount: amount, currency: code), "\(identifier) \(code) «\(text)»")
            }
        }
    }

    @Test(
        "whenTheTextIsNotAnAmount_CaptureAmountText_ShouldReadNothing",
        arguments: ["", "   ", "\u{200E}\u{00A0}", "$", "€", "twelve dollars", "Mill St. Coffee", "Card ··ABCD"])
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

    @Test("whenPennyCantReadTheAmount_ProblemLog_ShouldKeepWhatItReceivedForTheNewestThree")
    func keepsWhatItReceived() async throws {
        let suite = "penny-tests-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let problems = CaptureProblemLog(suiteName: suite)
        let (setup, reports) = try setup(problems: problems)
        await #expect(throws: ShortcutRefusal.unreadableAmount) {
            try await setup.actions.capture(
                merchant: "Esso", amountText: "douze\u{00A0}$", card: "Visa", regionCurrency: "CAD")
        }
        #expect(reports.all == [.refused(.unreadableAmount, received: CaptureInput(text: "douze\u{00A0}$"))])
        let problem = try #require(problems.unresolved.first)
        #expect(problem.received == CaptureInput(text: "douze\u{00A0}$"))
        // Invisible characters are spelled out, so the owner can tell us the exact text.
        #expect(problem.received?.description == "«douze‹U+00A0›$»")
        #expect(CaptureInput(text: nil).description == "no text")
        #expect(CaptureInput(text: "", value: 0, valueCurrency: "CAD").description == "«», currency 0 CAD")
        #expect(CaptureInput(text: "\u{200E}$1").description == "«‹U+200E›$1»")

        // A refusal that isn't about the amount keeps no text; only the newest three keep it.
        for minute in 1...4 {
            problems.record(
                .refused(.unreadableAmount, received: CaptureInput(text: "#\(minute)")),
                at: Self.noonDate.addingTimeInterval(60 * Double(minute)))
        }
        problems.record(.refused(.signedOut), at: Self.noonDate.addingTimeInterval(600))
        #expect(
            problems.unresolved.map(\.received?.text) == [nil, "#4", "#3", "#2", nil])
    }

    @Test(
        "whenShortcutsFillsTheCurrencyParameter_Capture_ShouldPreferItToTheText",
        arguments: [
            // value, its currency, text → minor units, currency
            ("12.34", "CAD", "garbled", 1234, "CAD"),
            ("12.34", "EUR", "$12.34", 1234, "EUR"),
            // No currency on the value: the text's, then the ledger's.
            ("5", "", "US$5.00", 500, "USD"),
            ("5", "", "", 500, "CAD"),
        ] as [(String, String, String, Int64, String)])
    func prefersTheCurrencyValue(value: String, valueCurrency: String, text: String, minor: Int64, currency: String)
        async throws
    {
        let (setup, _) = try setup()
        let kept = try await setup.actions.capture(
            merchant: "Esso", amountText: text, amountValue: Decimal(string: value), valueCurrency: valueCurrency,
            card: nil, regionCurrency: "CAD")
        #expect(kept.amount == minor)
        #expect(kept.currency == currency)
    }

    @Test("whenTheCurrencyParameterIsZero_Capture_ShouldReadTheTextInstead")
    func ignoresAZeroCurrencyValue() async throws {
        let (first, _) = try setup()
        let kept = try await first.actions.capture(
            merchant: "Esso", amountText: "12,34 $", amountValue: 0, valueCurrency: "CAD", card: nil,
            regionCurrency: "CAD")
        #expect(kept.amount == 1234)
        let (unread, reports) = try setup()
        await #expect(throws: ShortcutRefusal.unreadableAmount) {
            try await unread.actions.capture(
                merchant: "Esso", amountText: nil, amountValue: 0, valueCurrency: "CAD", card: nil,
                regionCurrency: "CAD")
        }
        #expect(
            reports.all == [
                .refused(.unreadableAmount, received: CaptureInput(text: nil, value: 0, valueCurrency: "CAD"))
            ])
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
