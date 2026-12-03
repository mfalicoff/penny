import Foundation
import PennyDomain
import Synchronization
import Testing

@testable import PennyData

/// Captured purchases in the Inbox and the Shortcuts actions (MAZ-291): the API calls, the rules
/// the web shares (`features/purchaseInbox/model.ts`), this device's capture queue and Siri's
/// Add expense. Fixture ids, `.test` addresses and made-up merchants only.
@Suite("Purchase inbox and Shortcuts")
@MainActor
struct PurchaseInboxTests {
    nonisolated static let itemJSON = """
        {"id":"p-1","merchant":"Mill St. Coffee","amount":675,"currency":"CAD","card":"Visa ··4412",
        "capturedAt":1794500000000,"createdAt":1794500001000,"status":"to_review","outcome":null,
        "entryId":null,"householdId":null,"resolvedAt":null}
        """
    /// 2026-11-08 12:00 UTC.
    nonisolated static let noon: Int64 = 1_794_139_200_000

    private func path(_ request: URLRequest?) -> String {
        guard let url = request?.url else { return "" }
        return "\(request?.httpMethod ?? "") \(url.path())\(url.query().map { "?\($0)" } ?? "")"
    }

    private func body(_ request: URLRequest?) -> [String: Any] {
        guard let data = request?.httpBody, let object = try? JSONSerialization.jsonObject(with: data) else {
            return [:]
        }
        return object as? [String: Any] ?? [:]
    }

    static func purchase(
        _ id: String = "p-1", merchant: String = "Mill St. Coffee", amount: Int64 = 675, currency: String = "CAD",
        card: String? = "Visa ··4412", at: Int64 = noon
    ) -> WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: id, merchant: merchant, amount: amount, currency: currency, card: card, capturedAt: at, createdAt: at)
    }

    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    // MARK: API

    @Test("whenAPurchaseIsCapturedListedAndResolved_APIClient_ShouldCallTheContractRoutes")
    func routes() async throws {
        let transport = StubTransport(json: Self.itemJSON)
        let client = try APIFixtures.client(transport: transport)
        let item = try await client.capturePurchase(
            WirePurchaseCapture(
                idempotencyKey: "ios:abc", merchant: "Mill St. Coffee", amount: 675, currency: "CAD",
                card: "Visa ··4412", capturedAt: Self.noon))
        #expect(item.merchant == "Mill St. Coffee")
        #expect(item.amount == 675)
        #expect(!item.isDone)
        _ = try await client.resolvePurchase(id: "p-1", WirePurchaseResolution(outcome: .added, entryId: "e-1"))
        _ = try await client.reopenPurchase(id: "p-1")
        #expect(
            transport.sent.map(path) == [
                "POST /api/purchase-inbox", "POST /api/purchase-inbox/p-1/resolve",
                "POST /api/purchase-inbox/p-1/reopen",
            ])
        #expect(body(transport.sent[0])["idempotencyKey"] as? String == "ios:abc")
        #expect(body(transport.sent[1])["outcome"] as? String == "added")
        #expect(body(transport.sent[1])["entryId"] as? String == "e-1")

        let list = StubTransport(json: #"{"items":[\#(Self.itemJSON)],"next":"p-1"}"#)
        let page = try await APIFixtures.client(transport: list).purchaseInbox(.done, before: "p-0")
        #expect(path(list.sent.first) == "GET /api/purchase-inbox?status=done&before=p-0")
        #expect(page.next == "p-1")
    }

    @Test("whenAKeyOrTheCardsBreakTheContract_APIClient_ShouldRefuseBeforeSending")
    func refusesInvalid() async throws {
        let transport = StubTransport(json: "{}")
        let client = try APIFixtures.client(transport: transport)
        await #expect(throws: APIError.invalidRequest(.invalidField("idempotencyKey"))) {
            try await client.capturePurchase(
                WirePurchaseCapture(
                    idempotencyKey: "has space", merchant: "A", amount: 1, currency: "CAD", card: nil, capturedAt: 0))
        }
        await #expect(throws: APIError.invalidRequest(.invalidField("cards"))) {
            try await client.replacePurchaseCards([
                WireCardAccount(card: "Visa", accountId: "a"), WireCardAccount(card: "VISA", accountId: "b"),
            ])
        }
        #expect(transport.sent.isEmpty)
    }

    @Test("whenTheMappingIsReplaced_APIClient_ShouldPutTheWholeList")
    func cards() async throws {
        let transport = StubTransport(json: #"{"cards":[{"card":"Visa ··4412","accountId":"visa"}]}"#)
        let cards = try await APIFixtures.client(transport: transport).replacePurchaseCards([
            WireCardAccount(card: "Visa ··4412", accountId: "visa")
        ])
        #expect(path(transport.sent.first) == "PUT /api/purchase-inbox/cards")
        #expect(cards.cards == [WireCardAccount(card: "Visa ··4412", accountId: "visa")])
    }

    // MARK: Capture rules

    @Test("whenTextIsLong_PurchaseCaptureRules_ShouldTrimAndCutOnACharacter")
    func truncation() {
        #expect(PurchaseCaptureRules.merchant("  Mill St. Coffee  ") == "Mill St. Coffee")
        #expect(PurchaseCaptureRules.merchant("   ") == nil)
        #expect(PurchaseCaptureRules.merchant(String(repeating: "a", count: 140))?.count == 100)
        // An emoji is two UTF-16 units: it is never cut in half.
        let card = PurchaseCaptureRules.card(String(repeating: "b", count: 49) + "💳💳")
        #expect(card?.utf16.count == 49)
        #expect(PurchaseCaptureRules.card(nil) == nil)
        #expect(PurchaseCaptureRules.card("  ") == nil)
    }

    @Test("whenAnAmountHasMoreDecimals_PurchaseCaptureRules_ShouldRoundToMinorUnits")
    func rounding() {
        #expect(PurchaseCaptureRules.minorUnits(Decimal(string: "6.755")!, currency: "CAD") == 676)
        #expect(PurchaseCaptureRules.minorUnits(Decimal(string: "6.754")!, currency: "CAD") == 675)
        #expect(PurchaseCaptureRules.minorUnits(Decimal(string: "1200.4")!, currency: "JPY") == 1200)
        #expect(PurchaseCaptureRules.minorUnits(Decimal(string: "1.2345")!, currency: "BHD") == 1235)
        #expect(PurchaseCaptureRules.minorUnits(1, currency: "XYZ") == nil)
    }

    @Test("whenAKeyIsChecked_PurchaseCaptureRules_ShouldFollowTheContractPattern")
    func keys() {
        #expect(PurchaseCaptureRules.isValidKey(PurchaseCaptureRules.newKey()))
        #expect(PurchaseCaptureRules.isValidKey("a.b_c:d-E9"))
        #expect(!PurchaseCaptureRules.isValidKey(""))
        #expect(!PurchaseCaptureRules.isValidKey(String(repeating: "a", count: 65)))
        #expect(!PurchaseCaptureRules.isValidKey("a/b"))
    }

    // MARK: Triage rules

    @Test("whenAMerchantWasAddedBefore_SuggestCategory_ShouldUseItsLastCategory")
    func suggestion() {
        let ledger = Offline.ledger([
            Offline.entry("1", "2026-10-01", title: "Mill St. Coffee"),
            LedgerEntry(
                id: "2", title: "mill st. coffee ", kind: .expense, total: 500, share: 500, categoryId: "groceries",
                date: .day("2026-11-01")),
            LedgerEntry(
                id: "3", title: "Other", kind: .expense, total: 500, share: 500, categoryId: "transport",
                date: .day("2026-11-02")),
            LedgerEntry(
                id: "4", title: "Other", kind: .expense, total: 500, share: 500, categoryId: "transport",
                date: .day("2026-11-03")),
        ])
        #expect(
            PurchaseInboxRules.suggestCategory(ledger, merchant: "Mill St. Coffee")
                == .init(category: ledger.categories[0], source: .last))
        // Never added: the chosen default, else the category used most.
        #expect(
            PurchaseInboxRules.suggestCategory(ledger, merchant: "Esso", defaultCategoryId: "other")?.category.id
                == "other")
        let usual = PurchaseInboxRules.suggestCategory(ledger, merchant: "Esso")
        #expect(usual?.category.id == "transport")
        #expect(usual?.source == .usual)
        // A default that is gone (or not an expense category) is skipped.
        #expect(
            PurchaseInboxRules.suggestCategory(ledger, merchant: "Esso", defaultCategoryId: "salary")?.source == .usual)
    }

    @Test("whenACardIsMapped_AccountForCard_ShouldIgnoreCaseAndSkipRemovedAccounts")
    func cardAccount() {
        let ledger = Offline.ledger()
        let cards = [
            WireCardAccount(card: "Visa ··4412", accountId: "visa"), WireCardAccount(card: "Amex", accountId: "gone"),
        ]
        #expect(PurchaseInboxRules.account(forCard: "visa ··4412 ", cards: cards, ledger: ledger)?.id == "visa")
        #expect(PurchaseInboxRules.account(forCard: "Amex", cards: cards, ledger: ledger) == nil)
        #expect(PurchaseInboxRules.account(forCard: "Mastercard", cards: cards, ledger: ledger) == nil)
        #expect(PurchaseInboxRules.account(forCard: nil, cards: cards, ledger: ledger) == nil)
    }

    @Test("whenAPurchaseIsInAnotherCurrency_Entry_ShouldConvertAtTheRateAndKeepTheOriginal")
    func conversion() throws {
        let steam = Self.purchase(merchant: "Steam", amount: 3499, currency: "USD", card: "Amex")
        let entry = try PurchaseInboxRules.entry(
            steam, id: "e", categoryId: "other", accountId: nil, date: .day("2026-11-08"), home: "CAD",
            rate: RateChoice(rate: "1.3742", status: .published, date: .day("2026-11-06")))
        #expect(entry.total == 4808)
        #expect(entry.share == 4808)
        #expect(entry.originalAmount == 3499)
        #expect(entry.originalCurrency == "USD")
        #expect(entry.rateDate == .day("2026-11-06"))
        #expect(throws: LedgerRuleError.missingRate) {
            try PurchaseInboxRules.entry(
                steam, id: "e", categoryId: "other", accountId: nil, date: .day("2026-11-08"), home: "CAD", rate: nil)
        }
        #expect(PurchaseInboxRules.homeAmount(steam, home: "CAD", rate: "1.3742") == 4808)
        #expect(PurchaseInboxRules.homeAmount(Self.purchase(), home: "CAD", rate: nil) == 675)
    }

    @Test("whenAReceiptOrAnEntryLooksTheSame_Matches_ShouldOfferThemReceiptsFirst")
    func matches() {
        let item = Self.purchase()
        let receipt = WireReceiptInboxItem(
            id: "r-1", from: "Mill St. Coffee", subject: "Your receipt", receivedAt: Self.noon + 60_000,
            status: "to_attach", senderVerified: true, expiresAt: nil, files: [])
        let far = WireReceiptInboxItem(
            id: "r-2", from: "Mill St. Coffee", subject: "Old", receivedAt: Self.noon - 3 * 86_400_000,
            status: "to_attach", senderVerified: true, expiresAt: nil, files: [])
        let other = WireReceiptInboxItem(
            id: "r-3", from: "Acme Store", subject: "Order 4412", receivedAt: Self.noon, status: "to_attach",
            senderVerified: true, expiresAt: nil, files: [])
        let ledger = Offline.ledger([
            LedgerEntry(
                id: "coffee", title: "Coffee", kind: .expense, total: 675, share: 675, categoryId: "food",
                accountId: "visa", date: .day("2026-11-08")),
            LedgerEntry(
                id: "old", title: "Coffee", kind: .expense, total: 675, share: 675, categoryId: "food",
                date: .day("2026-11-05")),
            LedgerEntry(
                id: "other", title: "Lunch", kind: .expense, total: 1200, share: 1200, categoryId: "food",
                date: .day("2026-11-08")),
        ])
        let found = PurchaseInboxRules.matches(
            item, ledger: ledger, receipts: [far, other, receipt], accountId: "visa", calendar: Self.utc)
        #expect(
            found == [.receipt(receipt, apartMilliseconds: 60_000), .entry(ledger.transactions[0], sameCard: true)])
        #expect(PurchaseInboxRules.apartText(60_000) == "a minute apart")
        #expect(PurchaseInboxRules.apartText(12 * 60_000) == "12 minutes apart")
        #expect(PurchaseInboxRules.apartText(3 * 3_600_000) == "3 hours apart")
        #expect(PurchaseInboxRules.apartText(86_400_000) == "a day apart")
        // An entry already claimed by another purchase is not offered again.
        #expect(
            PurchaseInboxRules.matches(
                item, ledger: ledger, receipts: [], accountId: nil, claimed: ["coffee"], calendar: Self.utc
            ).isEmpty)
    }

    @Test("whenSomePurchasesMatch_AddAllPlan_ShouldLeaveThemForReview")
    func addAll() {
        let plan = PurchaseInboxRules.addAllPlan([1, 2, 3, 4]) { $0.isMultiple(of: 2) }
        #expect(plan.add == [1, 3])
        #expect(plan.stay == [2, 4])
        #expect(PurchaseInboxRules.addCountLabel(3) == "Add 3 expenses")
        #expect(PurchaseInboxRules.countLabel(1) == "1 purchase to review")
        #expect(PurchaseInboxRules.inboxSummary(purchases: 4, receipts: 2) == "4 purchases and 2 receipts to review")
    }

    // MARK: The capture queue

    private func shortcuts(_ fileSystem: any LedgerFileSystem = DurableFileSystem(), at millis: Int64 = noon)
        -> ShortcutsStore
    {
        ShortcutsStore(
            files: LedgerFileStore(directory: Offline.directory(), fileSystem: fileSystem),
            now: { Date(timeIntervalSince1970: Double(millis) / 1000) })
    }

    private func captured(_ key: String, at: Int64 = noon, amount: Int64 = 675) -> CapturedPurchase {
        CapturedPurchase(
            idempotencyKey: key, merchant: "Mill St. Coffee", amount: amount, currency: "CAD", card: "Visa",
            capturedAt: at)
    }

    @Test("whenTheSameTapArrivesTwice_ShortcutsStore_ShouldKeepOnlyTheFirst")
    func duplicateTap() async throws {
        let store = shortcuts()
        let scope = Offline.scope()
        #expect(try await store.capture(captured("a"), for: scope) == .queued(captured("a")))
        #expect(try await store.capture(captured("b", at: Self.noon + 90_000), for: scope) == .duplicate(captured("a")))
        // Another amount, or the same one after the window, is another purchase.
        #expect(try await store.capture(captured("c", amount: 700), for: scope) == .queued(captured("c", amount: 700)))
        #expect(
            try await store.capture(captured("d", at: Self.noon + 200_000), for: scope) != .duplicate(captured("a")))
        #expect(await store.queued(for: scope).map(\.idempotencyKey) == ["a", "c", "d"])
    }

    @Test("whenTheDeviceIsLocked_ShortcutsStore_ShouldRefuseAndWriteNothing")
    func lockedQueue() async {
        let fileSystem = FaultyFileSystem()
        fileSystem.failReads.withLock { $0 = true }
        let store = shortcuts(fileSystem)
        await #expect(throws: ShortcutStorageError.unavailable) {
            try await store.capture(captured("a"), for: Offline.scope())
        }
        #expect(fileSystem.writes.withLock { $0 } == 0)
    }

    @Test("whenCapturesUpload_ShortcutsStore_ShouldSendEachKeyAndKeepWhatFailed")
    func upload() async throws {
        let store = shortcuts()
        let scope = Offline.scope()
        for key in ["a", "b", "c"] {
            _ = try await store.capture(captured(key, amount: key == "a" ? 1 : key == "b" ? 2 : 3), for: scope)
        }
        let service = FakePurchaseService()
        service.failures.withLock { $0 = ["b": .badRequest(message: nil, code: .purchaseInboxInvalidCapture)] }
        let first = await store.upload(for: scope, using: service)
        #expect(first.uploaded.count == 2)
        #expect(first.dropped == 1)
        #expect(await store.queued(for: scope).isEmpty)

        _ = try await store.capture(captured("d", at: Self.noon + 300_000), for: scope)
        _ = try await store.capture(captured("e", at: Self.noon + 600_000), for: scope)
        service.failures.withLock { $0 = ["d": .offline] }
        let offline = await store.upload(for: scope, using: service)
        #expect(offline.stopped)
        #expect(await store.queued(for: scope).map(\.idempotencyKey) == ["d", "e"])
        service.failures.withLock { $0 = ["d": .conflict(message: nil, code: .purchaseInboxFull)] }
        #expect(await store.upload(for: scope, using: service).inboxFull)
        #expect(await store.queued(for: scope).count == 2)
        #expect(service.sent.withLock { $0 }.map(\.idempotencyKey) == ["a", "b", "c", "d", "d"])
    }

    // MARK: The actions

    private func actions(
        _ account: ShortcutAccount, ledger: PennyDomain.Ledger? = Offline.ledger(),
        fileSystem: FaultyFileSystem = .init(),
        cards: [WireCardAccount] = [], defaultCategory: String? = nil
    ) throws -> (ShortcutActions, OfflineLedgerStore, ShortcutsStore) {
        let directory = Offline.directory()
        let files = LedgerFileStore(directory: directory, fileSystem: fileSystem)
        if let ledger {
            try files.save(
                LocalLedgerSnapshot(base: ledger, local: ledger, baseRevision: 1, lastSyncedAt: nil),
                for: Offline.scope())
        }
        let store = ShortcutsStore(files: files, now: { Date(timeIntervalSince1970: Double(Self.noon) / 1000) })
        var record = ShortcutsRecord()
        record.cards = cards
        record.defaultCategoryId = defaultCategory
        try files.saveShortcuts(record, for: Offline.scope())
        let calendar = TestCalendar("2026-11-08")
        let ledgers = OfflineLedgerStore(files: files, today: calendar.today)
        let counter = Mutex(0)
        let actions = ShortcutActions(
            account: { account }, ledgers: ledgers, shortcuts: store,
            now: { Date(timeIntervalSince1970: Double(Self.noon) / 1000) }, calendar: Self.utc,
            makeID: { "siri-\(counter.withLock { $0 += 1; return $0 })" })
        return (actions, ledgers, store)
    }

    @Test("whenPennyCantAddForThem_Actions_ShouldRefuseWithTheCardsWordsAndWriteNothing")
    func refusals() async throws {
        for (account, refusal) in [
            (ShortcutAccount.signedOut, ShortcutRefusal.signedOut), (.demo, .demo), (.locked, .lockedStorage),
            (.busy, .signedOut),
        ] {
            let (actions, ledgers, store) = try actions(account)
            await #expect(throws: refusal) { try await actions.addExpense(title: "Coffee", amount: 6.75) }
            await #expect(throws: refusal) {
                try await actions.capture(merchant: "Esso", amount: 62.3, currency: "CAD", card: "Visa")
            }
            #expect(await ledgers.engine(for: Offline.scope()).state.snapshot?.local.transactions.isEmpty ?? true)
            #expect(await store.queued(for: Offline.scope()).isEmpty)
        }
        let (actions, _, _) = try actions(.signedIn(Offline.scope()))
        await #expect(throws: ShortcutRefusal.notPositive) { try await actions.addExpense(title: "Refund", amount: -5) }
        await #expect(throws: ShortcutRefusal.notPositive) { try await actions.addExpense(title: "Zero", amount: 0) }
        await #expect(throws: ShortcutRefusal.notPositive) {
            try await actions.capture(merchant: "Esso", amount: 0, currency: "CAD", card: nil)
        }
        #expect(ShortcutRefusal.signedOut.title == "Sign in to Penny to add expenses.")
        #expect(ShortcutRefusal.notPositive.detail == "Refunds can't be added with Siri. Nothing was added.")
    }

    @Test("whenTheLedgerIsLocked_AddExpense_ShouldRefuseAsLockedStorage")
    func lockedLedger() async throws {
        let fileSystem = FaultyFileSystem()
        let (actions, _, _) = try actions(.signedIn(Offline.scope()), fileSystem: fileSystem)
        fileSystem.failReads.withLock { $0 = true }
        let before = fileSystem.writes.withLock { $0 }
        await #expect(throws: ShortcutRefusal.lockedStorage) {
            try await actions.addExpense(title: "Coffee", amount: 6.75)
        }
        await #expect(throws: ShortcutRefusal.lockedStorage) {
            try await actions.capture(merchant: "Esso", amount: 62.3, currency: "CAD", card: nil)
        }
        #expect(fileSystem.writes.withLock { $0 } == before)
    }

    @Test("whenSiriAddsOffline_AddExpense_ShouldSaveAPendingEntryWithTheCardsAccount")
    func addsOffline() async throws {
        let ledger = Offline.ledger([Offline.entry("old", "2026-10-01", title: "Coffee")])
        let (actions, ledgers, _) = try actions(
            .signedIn(Offline.scope()), ledger: ledger, cards: [WireCardAccount(card: "Visa ··4412", accountId: "visa")]
        )
        let added = try await actions.addExpense(
            title: " coffee ", amount: Decimal(string: "6.755")!, card: "visa ··4412")
        #expect(added.entry.total == 676)
        #expect(added.entry.title == "coffee")
        #expect(added.category.id == "food")
        #expect(added.account?.id == "visa")
        #expect(added.entry.date == .day("2026-11-08"))
        #expect(added.dialog == "Added coffee to Food & drinks.")
        let snapshot = try #require(await ledgers.engine(for: Offline.scope()).state.snapshot)
        #expect(snapshot.local.entry(id: added.entry.id) == added.entry)
        #expect(snapshot.pending.count == 1)
        // The same request again is a duplicate; Undo removes the expense.
        await #expect(throws: ShortcutRefusal.duplicate(added.entry)) {
            try await actions.addExpense(title: "Coffee", amount: 6.76, card: "Visa ··4412")
        }
        try await actions.undoExpense(id: added.entry.id)
        #expect(await ledgers.engine(for: Offline.scope()).state.snapshot?.local.entry(id: added.entry.id) == nil)
    }

    @Test("whenTheTitleIsNew_AddExpense_ShouldUseTheDefaultThenTheFirstExpenseCategory")
    func categoryFallback() async throws {
        let (withDefault, _, _) = try actions(.signedIn(Offline.scope()), defaultCategory: "other")
        #expect(
            try await withDefault.addExpense(title: "Esso", amount: 62.3, card: "Mastercard").category.id == "other")
        let (plain, _, _) = try actions(.signedIn(Offline.scope()))
        let added = try await plain.addExpense(title: "Esso", amount: 62.3, card: "Mastercard")
        #expect(added.category.id == "groceries")
        #expect(added.account == nil)
        // A category named in the request wins.
        #expect(
            try await plain.addExpense(title: "Metro", amount: 54.18, category: "transport").category.id == "transport")
    }

    @Test("whenTheDefaultCategoryIsSet_Settings_ShouldKeepItPerAccountAndCapturesShouldUseIt")
    func defaultCategoryPersists() async throws {
        let scope = Offline.scope()
        let other = Offline.scope(Offline.sam)
        let (actions, _, store) = try actions(.signedIn(scope))
        let settings = PurchaseInboxModel(service: FakePurchaseService(), store: store, scope: scope)
        await settings.reloadLocal()
        #expect(settings.defaultCategoryId == nil)
        await settings.setDefaultCategory("other")
        #expect(settings.defaultCategoryId == "other")

        // Saved for this account only: a fresh model (a relaunch) reads it back, another account doesn't.
        let relaunched = PurchaseInboxModel(service: FakePurchaseService(), store: store, scope: scope)
        await relaunched.reloadLocal()
        #expect(relaunched.defaultCategoryId == "other")
        #expect(try await store.record(for: scope).defaultCategoryId == "other")
        let otherAccount = PurchaseInboxModel(service: FakePurchaseService(), store: store, scope: other)
        await otherAccount.reloadLocal()
        #expect(otherAccount.defaultCategoryId == nil)

        // Add expense (Siri) uses it for a new title.
        #expect(try await actions.addExpense(title: "Esso", amount: 62.3).category.id == "other")
        // Capture purchase and Capture from notification queue the purchase; review suggests the default.
        _ = try await actions.capture(merchant: "Esso", amount: 62.3, currency: "CAD", card: nil)
        await relaunched.reloadLocal()
        let ledger = Offline.ledger()
        let captured = try #require(relaunched.toReview.first)
        #expect(
            PurchaseInboxRules.suggestCategory(
                ledger, merchant: captured.merchant, defaultCategoryId: relaunched.defaultCategoryId)?.category.id
                == "other")
    }

    @Test("whenTheLedgerWasNeverDownloaded_AddExpense_ShouldAskToOpenPennyFirst")
    func notDownloaded() async throws {
        let (actions, _, _) = try actions(.signedIn(Offline.scope()), ledger: nil)
        await #expect(throws: ShortcutRefusal.notLoaded) { try await actions.addExpense(title: "Coffee", amount: 6.75) }
    }

    @Test("whenTheAutomationCaptures_Capture_ShouldQueueSilentlyAndSkipTheSameTap")
    func captureQueues() async throws {
        let (actions, _, store) = try actions(.signedIn(Offline.scope()))
        let first = try await actions.capture(
            merchant: "  Steam ", amount: Decimal(string: "34.99")!, currency: "usd", card: "Amex ··1008")
        #expect(first.merchant == "Steam")
        #expect(first.amount == 3499)
        #expect(first.currency == "USD")
        #expect(first.capturedAt == Self.noon)
        let again = try await actions.capture(
            merchant: "Steam", amount: Decimal(string: "34.99")!, currency: "USD", card: "Amex ··1008")
        #expect(again == first)
        #expect(await store.queued(for: Offline.scope()) == [first])
    }

    // MARK: The model

    @Test("whenACaptureIsStillOnTheDevice_Model_ShouldListItAndUploadItBeforeResolving")
    func modelResolvesLocal() async throws {
        let store = shortcuts()
        let scope = Offline.scope()
        _ = try await store.capture(captured("a"), for: scope)
        let service = FakePurchaseService()
        let model = PurchaseInboxModel(service: service, store: store, scope: scope, available: { false })
        await model.reloadLocal()
        #expect(model.toReview.map(\.id) == ["local:a"])
        #expect(model.isLocal(model.toReview[0]))
        // Offline: triage waits, the capture stays.
        #expect(await model.resolve(model.toReview[0], .init(outcome: .discarded)) == PurchaseInboxFailure.offline)

        let online = PurchaseInboxModel(service: service, store: store, scope: scope)
        await online.reloadLocal()
        #expect(await online.resolve(online.toReview[0], .init(outcome: .discarded)) == nil)
        #expect(online.toReview.isEmpty)
        #expect(online.done.map(\.outcome) == ["discarded"])
        #expect(await store.queued(for: scope).isEmpty)
        // Undo.
        #expect(await online.reopen(online.done[0]) == nil)
        #expect(online.toReview.count == 1)
        #expect(online.done.isEmpty)
    }

    @Test("whenTheServerPredatesPurchases_Model_ShouldHideThemQuietly")
    func unsupported() async {
        let service = FakePurchaseService()
        service.listFailure.withLock { $0 = .notFound(message: nil) }
        let model = PurchaseInboxModel(service: service)
        await model.refresh(.toReview)
        #expect(model.isUnsupported)
        #expect(!model.isSupported)
        #expect(model.load(.toReview) == .loaded)
    }

    @Test("whenACardIsSaved_Model_ShouldReplaceTheMappingAndRefuseRepeats")
    func saveCards() async {
        let service = FakePurchaseService()
        let model = PurchaseInboxModel(service: service)
        #expect(await model.saveCard(original: nil, name: " Visa ··4412 ", accountId: "visa") == nil)
        #expect(model.cards == [WireCardAccount(card: "Visa ··4412", accountId: "visa")])
        #expect(await model.saveCard(original: nil, name: "visa ··4412", accountId: "amex") != nil)
        #expect(await model.saveCard(original: "Visa ··4412", name: "Visa ··4412", accountId: "amex") == nil)
        #expect(model.cards == [WireCardAccount(card: "Visa ··4412", accountId: "amex")])
        #expect(await model.saveCard(original: "Visa ··4412", name: "", accountId: nil) == nil)
        #expect(model.cards.isEmpty)
    }
}

/// A purchase Inbox in memory: captures by key (a key sent again answers the same item).
final class FakePurchaseService: PurchaseInboxService {
    let items = Mutex<[String: WirePurchaseInboxItem]>([:])
    let sent = Mutex<[WirePurchaseCapture]>([])
    let failures = Mutex<[String: APIError]>([:])
    let listFailure = Mutex<APIError?>(nil)
    let mapping = Mutex<[WireCardAccount]>([])

    func capture(_ capture: WirePurchaseCapture) async throws -> WirePurchaseInboxItem {
        sent.withLock { $0.append(capture) }
        if let failure = failures.withLock({ $0[capture.idempotencyKey] }) { throw failure }
        return items.withLock { items in
            if let stored = items.values.first(where: { $0.id == "srv-\(capture.idempotencyKey)" }) { return stored }
            let item = WirePurchaseInboxItem(
                id: "srv-\(capture.idempotencyKey)", merchant: capture.merchant, amount: capture.amount,
                currency: capture.currency, card: capture.card, capturedAt: capture.capturedAt,
                createdAt: capture.capturedAt)
            items[item.id] = item
            return item
        }
    }

    func purchases(_ filter: PurchaseInboxFilter, before: String?) async throws -> WirePurchaseInboxPage {
        if let failure = listFailure.withLock({ $0 }) { throw failure }
        let list = items.withLock { $0.values.filter { ($0.status == "done") == (filter == .done) } }
        return WirePurchaseInboxPage(items: list.sorted { $0.capturedAt > $1.capturedAt }, next: nil)
    }

    func resolve(id: String, _ resolution: WirePurchaseResolution) async throws -> WirePurchaseInboxItem {
        try items.withLock { items in
            guard var item = items[id] else { throw APIError.notFound(message: nil, code: .purchaseInboxNotFound) }
            item.status = "done"
            item.outcome = resolution.outcome.rawValue
            item.entryId = resolution.entryId
            items[id] = item
            return item
        }
    }

    func reopen(id: String) async throws -> WirePurchaseInboxItem {
        try items.withLock { items in
            guard var item = items[id] else { throw APIError.notFound(message: nil, code: .purchaseInboxNotFound) }
            item.status = "to_review"
            item.outcome = nil
            item.entryId = nil
            items[id] = item
            return item
        }
    }

    /// As the server splits (contract 2.9.0): the original keeps its oldest source, each other
    /// source becomes its own item.
    func split(id: String) async throws -> [WirePurchaseInboxItem] {
        try items.withLock { items in
            guard var item = items[id] else { throw APIError.notFound(message: nil, code: .purchaseInboxNotFound) }
            guard !item.isDone else { throw APIError.conflict(message: nil, code: .purchaseInboxAlreadyDone) }
            let sources = PurchaseSources.sources(of: item)
            let first = sources[0]
            item.merchant = first.merchant
            item.card = first.card
            item.capturedAt = first.capturedAt
            item.sources = [first]
            items[id] = item
            var parts = [item]
            for source in sources.dropFirst() {
                let part = WirePurchaseInboxItem(
                    id: "srv-\(source.idempotencyKey)", merchant: source.merchant, amount: item.amount,
                    currency: item.currency, card: source.card, capturedAt: source.capturedAt,
                    createdAt: source.capturedAt, sources: [source])
                items[part.id] = part
                parts.append(part)
            }
            return parts
        }
    }

    func cards() async throws -> WireCardAccounts { WireCardAccounts(cards: mapping.withLock { $0 }) }

    func replaceCards(_ cards: [WireCardAccount]) async throws -> WireCardAccounts {
        mapping.withLock { $0 = cards }
        return WireCardAccounts(cards: cards)
    }
}
