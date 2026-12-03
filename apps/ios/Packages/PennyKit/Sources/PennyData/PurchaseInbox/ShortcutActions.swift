public import Foundation
public import PennyDomain

/// Who the Shortcuts actions would act for (MAZ-291).
public enum ShortcutAccount: Equatable, Sendable {
    case signedIn(AccountScope)
    case signedOut
    /// The Keychain can't be read before the first unlock.
    case locked
    /// Penny is showing the temporary demo.
    case demo
    /// Signing out, or moving the account to its new email.
    case busy
}

/// Why an action wrote nothing, with the words of the `iphone-siri-refusals` card.
public enum ShortcutRefusal: Error, Equatable, Sendable {
    case signedOut
    case demo
    case lockedStorage
    /// The same request a moment ago: the first one was kept (`entry` when Siri added it).
    case duplicate(LedgerEntry?)
    case notPositive
    /// The ledger has not been downloaded to this device yet (signed in on a new device, offline).
    case notLoaded
    /// Capture purchase couldn't read the automation's amount (empty, or not an amount).
    case unreadableAmount
    /// Anything else: the save's own message.
    case failed(String)

    /// The first line, which Siri speaks.
    public var title: String {
        switch self {
        case .signedOut: "Sign in to Penny to add expenses."
        case .demo: "Penny is showing sample data."
        case .lockedStorage: "Unlock your iPhone once, then try again."
        case .duplicate: "You added this a minute ago."
        case .notPositive: "Say an amount above $0."
        case .notLoaded: "Open Penny once to download your entries, then try again."
        case .unreadableAmount: "Penny couldn't read the purchase's amount."
        case .failed(let message): message
        }
    }

    /// A stable name for logs and telemetry; never the words, which may quote a save error.
    public var code: String {
        switch self {
        case .signedOut: "signed_out"
        case .demo: "demo"
        case .lockedStorage: "locked_storage"
        case .duplicate: "duplicate"
        case .notPositive: "not_positive"
        case .notLoaded: "not_loaded"
        case .unreadableAmount: "unreadable_amount"
        case .failed: "failed"
        }
    }

    /// The second line.
    public var detail: String {
        switch self {
        case .signedOut, .notLoaded, .unreadableAmount, .failed: "Nothing was added."
        case .demo: "Sign in to add your own expenses. Nothing was added."
        case .lockedStorage: "Penny can't open your entries until then. Nothing was added."
        case .duplicate: "Penny kept the first one."
        case .notPositive: "Refunds can't be added with Siri. Nothing was added."
        }
    }

    /// Both lines, as one dialog.
    public var dialog: String { "\(title) \(detail)" }
}

/// What Siri added, for its result card (`iphone-siri-added`).
public struct ShortcutExpense: Equatable, Sendable {
    public var entry: LedgerEntry
    public var category: LedgerCategory
    public var account: PaymentAccount?
    public var currency: Currency

    public init(entry: LedgerEntry, category: LedgerCategory, account: PaymentAccount?, currency: Currency) {
        self.entry = entry
        self.category = category
        self.account = account
        self.currency = currency
    }

    /// "Added Coffee to Food & drinks."
    public var dialog: String { "Added \(entry.title) to \(category.name)." }
}

/// The rules of Siri's Add expense (MAZ-291), decided without the intent.
public enum ExpenseShortcutRules {
    /// The category: the last expense with the same title (trimmed, ignoring case), else the default
    /// category chosen in Settings › Shortcuts, else the first expense category. A category named
    /// in the request wins when it is an expense category.
    public static func category(
        title: String, ledger: Ledger, defaultCategoryId: String?, requested: String? = nil
    ) -> LedgerCategory? {
        let expense = ledger.categories.filter { $0.kind == .expense }
        if let requested = requested.map(PurchaseInboxRules.normalized), !requested.isEmpty,
            let named = expense.first(where: { PurchaseInboxRules.normalized($0.name) == requested })
        {
            return named
        }
        let name = PurchaseInboxRules.normalized(title)
        let last = ledger.transactions.filter { $0.kind == .expense && PurchaseInboxRules.normalized($0.title) == name }
            .max { $0.date < $1.date }
        if let last, let category = expense.first(where: { $0.id == last.categoryId }) { return category }
        if let defaultCategoryId, let category = expense.first(where: { $0.id == defaultCategoryId }) {
            return category
        }
        return expense.first
    }

    /// The account: one named in the request, else the card's mapping; none for an unmapped card.
    public static func account(card: String?, cards: [WireCardAccount], ledger: Ledger, requested: String? = nil)
        -> PaymentAccount?
    {
        if let requested = requested.map(PurchaseInboxRules.normalized), !requested.isEmpty,
            let named = ledger.accounts.first(where: { PurchaseInboxRules.normalized($0.name) == requested })
        {
            return named
        }
        return PurchaseInboxRules.account(forCard: card, cards: cards, ledger: ledger)
    }

    /// The same request: the title (trimmed, ignoring case), the amount and the card.
    public static func fingerprint(title: String, amount: Int64, card: String?) -> String {
        [PurchaseInboxRules.normalized(title), String(amount), PurchaseInboxRules.normalized(card ?? "")]
            .joined(separator: "\u{1F}")
    }
}

/// The App Intents' work (MAZ-291), in the app's process with its own offline ledger and
/// Shortcuts store, so an action never races the app. Every refusal writes nothing.
public struct ShortcutActions: Sendable {
    let account: @Sendable () async -> ShortcutAccount
    let ledgers: OfflineLedgerStore
    let shortcuts: ShortcutsStore
    let now: @Sendable () -> Date
    let calendar: Calendar
    let makeID: @Sendable () -> String
    /// After a save: ask the app to sync (and upload captures) when it can.
    let saved: @Sendable (AccountScope) async -> Void
    /// After every capture, kept or refused: the log and Settings › Shortcuts, because the
    /// automation shows nothing while paying.
    let reported: @Sendable (CaptureReport) async -> Void

    public init(
        account: @escaping @Sendable () async -> ShortcutAccount, ledgers: OfflineLedgerStore,
        shortcuts: ShortcutsStore, now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current,
        makeID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        saved: @escaping @Sendable (AccountScope) async -> Void = { _ in },
        reported: @escaping @Sendable (CaptureReport) async -> Void = { _ in }
    ) {
        self.account = account
        self.ledgers = ledgers
        self.shortcuts = shortcuts
        self.now = now
        self.calendar = calendar
        self.makeID = makeID
        self.saved = saved
        self.reported = reported
    }

    private func scope() async throws(ShortcutRefusal) -> AccountScope {
        switch await account() {
        case .signedIn(let scope): return scope
        case .signedOut, .busy: throw .signedOut
        case .locked: throw .lockedStorage
        case .demo: throw .demo
        }
    }

    // MARK: Capture purchase (the Apple Pay automation)

    /// Capture purchase as the automation runs it: the Transaction's Amount as text ("$12.34",
    /// "12,34 €", "ARS 23,400.00"), and a merchant or card that may be empty. A bare number or a
    /// shared symbol ("$", "¥", "kr") reads as the ledger's currency when it's one of them, else
    /// `regionCurrency` (the iPhone's region, which formats the amount).
    ///
    /// `amountValue` is the optional Currency parameter: when Shortcuts fills it with a non-zero
    /// amount, Penny uses it before the text. Its currency falls back to the text's, then to the
    /// preferred ones. When the amount is the problem, the refusal carries what came in
    /// (`CaptureInput`) for Settings › Shortcuts.
    @discardableResult
    public func capture(
        merchant: String?, amountText: String?, amountValue: Decimal? = nil, valueCurrency: String? = nil,
        card: String?, regionCurrency: String?, locale: Locale = .current, at date: Date? = nil
    ) async throws(ShortcutRefusal) -> CapturedPurchase {
        let input = CaptureInput(text: amountText, value: amountValue, valueCurrency: valueCurrency)
        return try await reporting(input) { () async throws(ShortcutRefusal) -> CapturedPurchase in
            let scope = try await scope()
            var preferred: [String] = []
            let engine = await ledgers.engine(for: scope)
            if await engine.load() == .ready, let ledger = await engine.state.snapshot?.local {
                preferred.append(ledger.currency.rawValue)
            }
            if let regionCurrency { preferred.append(regionCurrency) }
            let parsed = amountText.flatMap { CaptureAmountText.parse($0, preferred: preferred, locale: locale) }
            if let amountValue, amountValue != 0 {
                let code =
                    [valueCurrency?.uppercased(), parsed?.currency, preferred.first].lazy
                    .compactMap(\.self).first(where: Currencies.isCurrency) ?? "USD"
                return try await queue(
                    merchant: merchant ?? "", amount: amountValue, currency: code, card: card, at: date, for: scope)
            }
            guard let parsed else { throw .unreadableAmount }
            return try await queue(
                merchant: merchant ?? "", amount: parsed.amount, currency: parsed.currency, card: card, at: date,
                for: scope)
        }
    }

    /// Keeps the purchase on this device for the Inbox, silently. It uploads on the next sync.
    @discardableResult
    public func capture(merchant: String, amount: Decimal, currency: String, card: String?, at date: Date? = nil)
        async throws(ShortcutRefusal) -> CapturedPurchase
    {
        try await reporting { () async throws(ShortcutRefusal) -> CapturedPurchase in
            let scope = try await scope()
            return try await queue(
                merchant: merchant, amount: amount, currency: currency, card: card, at: date, for: scope)
        }
    }

    /// `input`: what the automation gave for the amount, kept with an amount refusal.
    private func reporting(
        _ input: CaptureInput? = nil, _ work: () async throws(ShortcutRefusal) -> CapturedPurchase
    ) async throws(ShortcutRefusal) -> CapturedPurchase {
        do {
            let purchase = try await work()
            await reported(.saved)
            return purchase
        } catch {
            switch error {
            case .unreadableAmount, .notPositive: await reported(.refused(error, received: input))
            default: await reported(.refused(error))
            }
            throw error
        }
    }

    // MARK: Capture from notification (iOS 27's App Notification automation, MAZ-297)

    /// What Capture from notification did. A skip isn't an error: the automation runs silently,
    /// so it's recorded on this device (Settings › Shortcuts › Skipped notifications) instead.
    public enum NotificationOutcome: Equatable, Sendable {
        case captured(CapturedPurchase)
        case skipped(NotificationSkipReason)
    }

    /// Capture from notification as the automation runs it: the notification's Title, Subtitle
    /// and Body and the app it came from (`app`: the other app's name). It reads them with the
    /// source's rules (`NotificationCaptureRules`) and keeps the purchase on this device for the
    /// Inbox, like Capture purchase: no question, offline, the same notification kept once. A
    /// refusal keeps the received text with it, on this device only.
    @discardableResult
    public func captureNotification(
        title: String?, subtitle: String?, body: String?, source: NotificationSource, app: String? = nil,
        regionCurrency: String?, locale: Locale = .current, at date: Date? = nil
    ) async throws(ShortcutRefusal) -> NotificationOutcome {
        let received = ReceivedNotification(title: title, subtitle: subtitle, body: body)
        let app =
            source == .other ? PurchaseCaptureRules.card(app).map { PurchaseCaptureRules.truncated($0, to: 30) } : nil
        let when = date ?? now()
        let input = CaptureInput(text: Self.describe(received))
        do {
            let scope = try await scope()
            var preferred: [String] = []
            let engine = await ledgers.engine(for: scope)
            if await engine.load() == .ready, let ledger = await engine.state.snapshot?.local {
                preferred.append(ledger.currency.rawValue)
            }
            if let regionCurrency { preferred.append(regionCurrency) }
            switch NotificationCaptureRules.read(received, from: source, app: app, preferred: preferred, locale: locale)
            {
            case .skip(let reason):
                shortcuts.notifications.skipped(
                    SkippedNotification(at: when, source: source, app: app, reason: reason, received: received))
                return .skipped(reason)
            case .purchase(let merchant, let amount, let currency, let card):
                let millis = Int64((when.timeIntervalSince1970 * 1000).rounded())
                let key = NotificationCaptureRules.key(received, from: source, app: app, at: millis)
                let purchase = try await queue(
                    merchant: merchant, amount: amount, currency: currency, card: card, at: when, for: scope,
                    key: key, source: source.kind, sourceApp: app)
                shortcuts.notifications.captured(
                    key: purchase.idempotencyKey, source: source.kind, app: app, text: received, at: when)
                await reported(.saved)
                return .captured(purchase)
            }
        } catch {
            await reported(.refused(error, received: input))
            throw error
        }
    }

    /// The received text as the refusal keeps it: "Title: …, Subtitle: …, Body: …".
    static func describe(_ received: ReceivedNotification) -> String? {
        let parts = [("Title", received.title), ("Subtitle", received.subtitle), ("Body", received.body)]
            .compactMap { label, text in text.map { "\(label): \($0)" } }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private func queue(
        merchant: String, amount: Decimal, currency: String, card: String?, at date: Date?, for scope: AccountScope,
        key: String? = nil, source: PurchaseSourceKind = .applePay, sourceApp: String? = nil
    ) async throws(ShortcutRefusal) -> CapturedPurchase {
        let code = currency.uppercased()
        guard amount > 0 else { throw .notPositive }
        guard Currencies.isCurrency(code), let minor = PurchaseCaptureRules.minorUnits(amount, currency: code),
            minor > 0
        else { throw amount > 0 ? .failed("Penny doesn't know this currency.") : .notPositive }
        let at = date ?? now()
        let purchase = CapturedPurchase(
            idempotencyKey: key ?? PurchaseCaptureRules.newKey(),
            merchant: PurchaseCaptureRules.merchant(merchant) ?? PurchaseSources.name(source, app: sourceApp),
            amount: minor, currency: code, card: PurchaseCaptureRules.card(card),
            capturedAt: Int64((at.timeIntervalSince1970 * 1000).rounded()), source: source, sourceApp: sourceApp)
        if source == .applePay {
            shortcuts.notifications.captured(
                key: purchase.idempotencyKey, source: .applePay, app: nil, text: nil, at: at)
        }
        let outcome: ShortcutsStore.CaptureOutcome
        do {
            outcome = try await shortcuts.capture(purchase, for: scope)
        } catch .unavailable {
            throw .lockedStorage
        } catch {
            throw .failed(LedgerSaveError.writeFailed.message)
        }
        switch outcome {
        case .queued(let queued):
            await saved(scope)
            return queued
        case .duplicate(let first):
            return first
        }
    }

    // MARK: Add expense (Siri)

    /// Adds an expense to the ledger on this device now (it syncs later), in the ledger's currency.
    /// The signed-in account's ledger on this device, for Ask Penny (MAZ-298). Read only.
    public func ledgerForAsk() async throws(ShortcutRefusal) -> Ledger {
        let scope = try await scope()
        let engine = await ledgers.engine(for: scope)
        switch await engine.load() {
        case .ready: break
        case .unavailable: throw .lockedStorage
        case .notLoaded: throw .notLoaded
        case .unreadable, .newerFormat: throw .failed(LedgerSaveError.storageUnreadable.message)
        case .removed: throw .signedOut
        }
        guard let ledger = await engine.state.snapshot?.local else { throw .notLoaded }
        return ledger
    }

    public func addExpense(
        title: String, amount: Decimal, card: String? = nil, category requested: String? = nil,
        account requestedAccount: String? = nil
    ) async throws(ShortcutRefusal) -> ShortcutExpense {
        let scope = try await scope()
        guard amount > 0 else { throw .notPositive }
        let engine = await ledgers.engine(for: scope)
        switch await engine.load() {
        case .ready: break
        case .unavailable: throw .lockedStorage
        case .notLoaded: throw .notLoaded
        case .unreadable, .newerFormat: throw .failed(LedgerSaveError.storageUnreadable.message)
        case .removed: throw .signedOut
        }
        guard let ledger = await engine.state.snapshot?.local else { throw .notLoaded }
        let record: ShortcutsRecord
        do {
            record = try await shortcuts.record(for: scope)
        } catch {
            throw .lockedStorage
        }
        guard let minor = PurchaseCaptureRules.minorUnits(amount, currency: ledger.currency.rawValue), minor > 0 else {
            throw .notPositive
        }
        guard let name = PurchaseCaptureRules.merchant(title) else {
            throw .failed(LedgerRuleError.missingTitle.message)
        }
        let fingerprint = ExpenseShortcutRules.fingerprint(title: name, amount: minor, card: card)
        if let recent = try? await shortcuts.recentExpense(fingerprint: fingerprint, for: scope) {
            throw .duplicate(ledger.entry(id: recent.entryId))
        }
        guard
            let category = ExpenseShortcutRules.category(
                title: name, ledger: ledger, defaultCategoryId: record.defaultCategoryId, requested: requested)
        else { throw .failed(LedgerRuleError.chooseCategory.message) }
        let account = ExpenseShortcutRules.account(
            card: card, cards: record.cards, ledger: ledger, requested: requestedAccount)
        let entry = LedgerEntry(
            id: makeID(), title: name, kind: .expense, total: minor, share: minor, categoryId: category.id,
            accountId: account?.id, date: PennyDomain.CalendarDate(now(), in: calendar))
        do {
            try await engine.commit(.saveEntry(entry))
        } catch {
            switch error {
            case .signingOut, .changingEmail, .unavailable: throw .signedOut
            case .notLoaded: throw .notLoaded
            default: throw .failed(error.message)
            }
        }
        try? await shortcuts.rememberExpense(entryId: entry.id, fingerprint: fingerprint, for: scope)
        await saved(scope)
        return ShortcutExpense(entry: entry, category: category, account: account, currency: ledger.currency)
    }

    /// The result card's Undo: deletes the expense Siri just added, unless it changed since.
    public func undoExpense(id: String) async throws(ShortcutRefusal) {
        let scope = try await scope()
        let engine = await ledgers.engine(for: scope)
        guard await engine.load() == .ready, let entry = await engine.state.snapshot?.local.entry(id: id) else {
            throw .failed("This expense isn't on this iPhone anymore.")
        }
        do {
            try await engine.commit(.deleteEntry(entry))
        } catch {
            throw .failed(error.message)
        }
        await shortcuts.forgetExpense(entryId: id, for: scope)
        await saved(scope)
    }
}
