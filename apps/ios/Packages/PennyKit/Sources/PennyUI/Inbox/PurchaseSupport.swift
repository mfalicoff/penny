import Foundation
import Observation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The words of the Inbox's purchases (MAZ-291, `iphone-inbox-captured`, `iphone-capture-*`),
/// decided without a view so tests read them. Merchant and card names are shown verbatim.
enum PurchaseText {
    static func date(_ millis: Int64) -> Date { PurchaseInboxRules.date(millis) }

    private static func time(_ millis: Int64) -> String {
        date(millis).formatted(.dateTime.hour().minute())
    }

    private static func day(_ millis: Int64, now: Date, calendar: Calendar) -> String {
        let when = date(millis)
        let sameYear = calendar.component(.year, from: when) == calendar.component(.year, from: now)
        return sameYear
            ? when.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            : when.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
    }

    /// The list's when: "8:05 AM" today, "Yesterday", then "Sun, Nov 8".
    static func listWhen(_ millis: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date(millis), inSameDayAs: now) { return time(millis) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date(millis), inSameDayAs: yesterday)
        {
            return "Yesterday"
        }
        return day(millis, now: now, calendar: calendar)
    }

    /// Add all's shorter when: "Today", "Yesterday", "Sun, Nov 8".
    static func shortWhen(_ millis: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(date(millis), inSameDayAs: now) ? "Today" : listWhen(millis, now: now, calendar: calendar)
    }

    /// The sheet's when: "Today, 8:05 AM", "Yesterday, 6:40 PM", "Sun, Nov 8, 9:14 PM".
    static func capturedWhen(_ millis: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        let short = shortWhen(millis, now: now, calendar: calendar)
        return "\(short), \(time(millis))"
    }

    /// "Apple Pay · Amex ··1008 · Sun, Nov 8, 9:14 PM", or the notification's app ("Wallet · …", MAZ-297).
    static func source(_ item: WirePurchaseInboxItem, now: Date = Date()) -> String {
        [PurchaseSources.sources(of: item)[0].name, item.card, capturedWhen(item.capturedAt, now: now)].compactMap {
            $0
        }.joined(separator: " · ")
    }

    /// The row's line: "Food & drinks · Visa · 8:05 AM" (the card's account, else the card).
    static func meta(_ facts: PurchaseFacts, now: Date = Date()) -> String {
        [
            facts.suggestion?.category.name, facts.account?.name ?? facts.item.card,
            listWhen(facts.item.capturedAt, now: now),
        ]
        .compactMap { $0 }.joined(separator: " · ")
    }

    /// Why the category was picked, beside the CATEGORY heading.
    static func suggestionReason(_ suggestion: PurchaseInboxRules.CategorySuggestion?, merchant: String) -> String? {
        switch suggestion?.source {
        case .last?: "Suggested from your last \(merchant) entry"
        case .chosenDefault?: "Your default for new merchants"
        case .usual?: "Your most used category"
        case nil: nil
        }
    }

    /// "Done" rows say how the purchase left.
    static func outcome(_ item: WirePurchaseInboxItem) -> String {
        switch item.outcome {
        case "added": "Added"
        case "attached": "Attached"
        case "discarded": "Discarded"
        default: "Done"
        }
    }

    /// The match card's reason for an entry: "An entry you added today, same amount and card".
    static func entryReason(_ entry: LedgerEntry, sameCard: Bool, today: CalendarDate) -> String {
        let when: String
        if entry.date == today {
            when = "today"
        } else if entry.date == today.adding(days: -1) {
            when = "yesterday"
        } else {
            when = "on \(DayText.short(entry.date, today: today))"
        }
        return "An entry you added \(when), same amount\(sameCard ? " and card" : "")"
    }

    /// "Emailed today, 8:06 AM".
    static func emailed(_ receivedAt: Int64, now: Date = Date()) -> String {
        let text = capturedWhen(receivedAt, now: now)
        return
            "Emailed \(text.hasPrefix("Today") || text.hasPrefix("Yesterday") ? text.prefix(1).lowercased() + text.dropFirst() : text)"
    }

    /// The amount as paid: "US$34.99" (a foreign currency names itself), "$6.75" at home.
    static func paid(_ item: WirePurchaseInboxItem, home: String) -> String {
        CurrencyText.amount(item.amount, code: item.currency, home: home)
    }

    /// The toast's line: "Metro · $54.18".
    static func toastDetail(_ item: WirePurchaseInboxItem, home: String) -> String {
        "\(item.merchant) · \(paid(item, home: home))"
    }

    static let offline = "Connect to the internet to review purchases."

    /// A shared trip's dates in Split with: "Nov 12–19", "Nov 28 – Dec 3".
    static func tripDates(_ trip: WireHouseholdTrip) -> String {
        guard let start = CalendarDate(trip.startDate), let end = CalendarDate(trip.endDate) else { return "" }
        let first = DayText.date(start).formatted(.dateTime.month(.abbreviated).day())
        if start == end { return first }
        if start.year == end.year, start.month == end.month { return "\(first)–\(end.day)" }
        return "\(first) – \(DayText.date(end).formatted(.dateTime.month(.abbreviated).day()))"
    }
}

/// What the Inbox knows about one purchase: its suggested category and the card's account, the
/// amount at home, and what it may be the same as.
struct PurchaseFacts: Identifiable {
    let item: WirePurchaseInboxItem
    let suggestion: PurchaseInboxRules.CategorySuggestion?
    let account: PaymentAccount?
    let homeAmount: Int64?
    let rate: RateChoice?
    let matches: [PurchaseInboxRules.Match]
    let isLocal: Bool

    var id: String { item.id }
    var isForeign: Bool { homeAmount == nil || rate != nil }
    var receiptMatch: Bool {
        matches.contains { if case .receipt = $0 { return true } else { return false } }
    }
    /// The card has no account (shown as "No account for this card").
    var unmappedCard: Bool { item.card != nil && account == nil }
}

/// Published rates for the purchases' days, asked once per currency and day.
@MainActor
@Observable
final class PurchaseRates {
    private(set) var found: [String: RateChoice] = [:]
    private(set) var sources: [String: String] = [:]
    /// What was looked up, kept when the person types their own rate so the sheet can offer it back.
    private(set) var publishedRates: [String: RateChoice] = [:]
    @ObservationIgnored private var asked: Set<String> = []

    static func key(_ currency: String, _ day: CalendarDate) -> String { "\(currency)|\(day)" }

    func rate(for item: WirePurchaseInboxItem, home: String) -> RateChoice? {
        found[Self.key(item.currency, PurchaseInboxRules.day(item.capturedAt))]
    }

    func source(for item: WirePurchaseInboxItem) -> String? {
        sources[Self.key(item.currency, PurchaseInboxRules.day(item.capturedAt))]
    }

    /// Looks up what's missing for `items` in `home`.
    func load(_ items: [WirePurchaseInboxItem], home: Currency, model: ExchangeRateModel) async {
        for item in items where item.currency != home.rawValue {
            let day = PurchaseInboxRules.day(item.capturedAt)
            let key = Self.key(item.currency, day)
            guard asked.insert(key).inserted else { continue }
            if case .found(let choice, let source) = await model.lookup(item.currency, home: home, date: day) {
                found[key] = choice
                publishedRates[key] = choice
                sources[key] = source
            }
        }
    }

    func published(for item: WirePurchaseInboxItem) -> RateChoice? {
        publishedRates[Self.key(item.currency, PurchaseInboxRules.day(item.capturedAt))]
    }

    /// The person typed a rate in the sheet, or went back to the published one.
    func set(_ choice: RateChoice, for item: WirePurchaseInboxItem) {
        found[Self.key(item.currency, PurchaseInboxRules.day(item.capturedAt))] = choice
    }
}

extension ShellModel {
    /// The facts of every purchase in `items`, entries claimed once: an entry already offered to
    /// a newer purchase isn't offered to another.
    func purchaseFacts(_ items: [WirePurchaseInboxItem], ledger: Ledger, rates: PurchaseRates) -> [PurchaseFacts] {
        let inbox = purchaseInbox
        let receipts = receiptInbox.list(.toAttach)
        var claimed = Set<String>()
        return items.map { item in
            let account = PurchaseInboxRules.account(forCard: item.card, cards: inbox.cards, ledger: ledger)
            let rate = rates.rate(for: item, home: ledger.currency.rawValue)
            let matches =
                item.isDone
                ? []
                : PurchaseInboxRules.matches(
                    item, ledger: ledger, receipts: receipts, accountId: account?.id, claimed: claimed)
            for case .entry(let entry, _) in matches { claimed.insert(entry.id) }
            return PurchaseFacts(
                item: item,
                suggestion: PurchaseInboxRules.suggestCategory(
                    ledger, merchant: item.merchant, defaultCategoryId: inbox.defaultCategoryId),
                account: account,
                homeAmount: PurchaseInboxRules.homeAmount(item, home: ledger.currency.rawValue, rate: rate?.rate),
                rate: item.currency == ledger.currency.rawValue ? nil : rate,
                matches: matches, isLocal: inbox.isLocal(item))
        }
    }

    // MARK: Triage

    /// Add: saves the expense on this device (it syncs like any entry), then takes the purchase out
    /// of To review. Undo removes the expense and puts the purchase back. Returns the failure.
    /// `extras` are the purchase sheet's pages: the personal split, a receipt, a repeat (which
    /// starts a schedule in Recurring, as Add entry does), a trip and a note.
    func addPurchase(
        _ item: WirePurchaseInboxItem, title: String, categoryId: String, accountId: String?,
        date: CalendarDate, rate: RateChoice?, extras: PurchaseInboxRules.Extras = .init()
    ) async -> String? {
        guard let ledger = workspace.load.ledger else {
            return SaveFailure.unavailable("Wait for your entries to load.").message
        }
        let draft = PurchaseInboxRules.draft(
            item, title: title, categoryId: categoryId, accountId: accountId, date: date,
            home: ledger.currency.rawValue, rate: rate, extras: extras)
        let entry: LedgerEntry
        let rule: RecurringRule?
        do throws(LedgerRuleError) {
            (entry, rule) = try draft.build(
                categories: ledger.categories, home: ledger.currency, makeID: { UUID().uuidString.lowercased() })
        } catch {
            return error == .missingRate ? "Enter the exchange rate." : error.message
        }
        let summary = ChangeSummary(
            title: "Expense added",
            detail: "\(entry.title) · \(PurchaseText.paid(item, home: ledger.currency.rawValue))",
            kind: .expense, categoryId: categoryId, entryId: entry.id)
        if let failure = await commit(.saveEntry(entry, original: nil, rule: rule), summary: summary) {
            return failure.message
        }
        if let failure = await purchaseInbox.resolve(item, WirePurchaseResolution(outcome: .added, entryId: entry.id)) {
            return "The expense was added, but the purchase is still in your Inbox. \(failure)"
        }
        if extras.receipt != nil { Task { await receiptInbox.linksChanged() } }
        let inbox = purchaseInbox
        let resolvedID = purchaseInbox.done.first { $0.entryId == entry.id }?.id
        alsoOnUndo {
            guard let resolvedID, let done = inbox.item(id: resolvedID) else { return nil }
            return await inbox.reopen(done)
        }
        return nil
    }

    /// Attach to an entry that already exists: nothing new is added, the purchase leaves To review.
    func attachPurchase(_ item: WirePurchaseInboxItem, to entry: LedgerEntry) async -> String? {
        if let failure = await purchaseInbox.resolve(
            item, WirePurchaseResolution(outcome: .attached, entryId: entry.id))
        {
            return failure
        }
        let inbox = purchaseInbox
        let resolved = inbox.done.first { $0.entryId == entry.id && $0.outcome == "attached" }
        notify(
            ChangeSummary(
                title: "Purchase attached", detail: "\(entry.title) already has it. Nothing new was added.",
                kind: .expense, categoryId: entry.categoryId)
        ) {
            guard let resolved else { return nil }
            return await inbox.reopen(resolved)
        }
        return nil
    }

    /// Attach to an emailed receipt: one expense, with the receipt's file on it.
    func attachPurchase(
        _ facts: PurchaseFacts, toReceipt receipt: WireReceiptInboxItem, ledger: Ledger
    ) async -> String? {
        let files = ReceiptInboxRules.attachableFiles(receipt)
        guard let file = files.first(where: { $0.kind == "attachment" }) ?? files.first else {
            return "This email has no file to attach."
        }
        guard let category = facts.suggestion?.category ?? ledger.categoriesByUse(.expense).first else {
            return LedgerRuleError.chooseCategory.message
        }
        return await addPurchase(
            facts.item, title: facts.item.merchant, categoryId: category.id, accountId: facts.account?.id,
            date: PurchaseInboxRules.day(facts.item.capturedAt), rate: facts.rate,
            extras: .init(receipt: ReceiptInboxRules.reference(file)))
    }

    /// Discard, with Undo in the toast (`iphone-capture-discard`).
    func discardPurchase(_ facts: PurchaseFacts, home: String) async -> String? {
        let item = facts.item
        if let failure = await purchaseInbox.resolve(item, WirePurchaseResolution(outcome: .discarded)) {
            return failure
        }
        let inbox = purchaseInbox
        let resolved = inbox.done.first
        notify(
            ChangeSummary(
                title: "Purchase discarded", detail: PurchaseText.toastDetail(item, home: home), kind: .expense,
                categoryId: facts.suggestion?.category.id)
        ) {
            guard let resolved, resolved.outcome == "discarded" else { return nil }
            return await inbox.reopen(resolved)
        }
        return nil
    }

    /// Add all: each purchase that matches nothing, with its suggested category and its card's
    /// account. Returns how many were added and the first failure.
    func addAllPurchases(_ plan: [PurchaseFacts]) async -> (added: Int, failure: String?) {
        var added = 0
        var failure: String?
        for facts in plan {
            guard let category = facts.suggestion?.category else {
                failure = failure ?? LedgerRuleError.chooseCategory.message
                continue
            }
            if let problem = await addPurchase(
                facts.item, title: facts.item.merchant, categoryId: category.id, accountId: facts.account?.id,
                date: PurchaseInboxRules.day(facts.item.capturedAt), rate: facts.rate)
            {
                failure = failure ?? problem
            } else {
                added += 1
            }
        }
        if added > 0 {
            notify(
                added == 1 ? "1 expense added" : "\(added) expenses added",
                detail: "You can still edit them in Activity.")
        }
        return (added, failure)
    }
}

/// A small capsule on a purchase row: "Matches a receipt", "Not synced yet", "No account for this card".
struct PurchaseChip: View {
    enum Tone { case match, pending, neutral }
    let title: String
    var symbol: String?
    let tone: Tone

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.caption2.weight(.semibold)).accessibilityHidden(true) }
            Text(title)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(background, in: Capsule())
    }

    private var foreground: Color {
        switch tone {
        case .match: PennyColor.tintText
        case .pending: PennyColor.pending
        case .neutral: PennyColor.secondaryLabel
        }
    }

    private var background: Color {
        switch tone {
        case .match: PennyColor.tint.opacity(0.12)
        case .pending: PennyColor.pending.opacity(0.14)
        case .neutral: PennyColor.fill
        }
    }
}

/// One purchase in the Inbox: its suggested category's tile, the merchant, the amount at home
/// (and as paid, in another currency), the category, card and when, and its chips.
struct PurchaseRow: View {
    @Environment(ShellModel.self) private var shell
    let facts: PurchaseFacts
    let home: String
    var showsOutcome = false
    /// Each purchase's source badges (MAZ-297): when any in the list came from a notification.
    var showsSources = false
    /// Beside the iPad pane: "Merged" sits after the badges instead of on its own line.
    var inPane = false

    var body: some View {
        let item = facts.item
        let category = facts.suggestion?.category
        HStack(alignment: .top, spacing: 12) {
            CategoryIcon(
                symbol: EntryText.tileSymbol(.expense, category: category),
                color: EntryText.tileColor(.expense, category: category, id: category?.id ?? ""))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: item.merchant).font(.headline).foregroundStyle(PennyColor.label).lineLimit(1)
                    Spacer(minLength: 8)
                    if let amount = facts.homeAmount {
                        MoneyText(amount, meaning: .expense, currency: home, style: .headline)
                    } else {
                        Text(PurchaseText.paid(item, home: home)).font(.headline.monospacedDigit())
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: PurchaseText.meta(facts, now: shell.now())).font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                    Spacer(minLength: 8)
                    if item.currency != home, facts.homeAmount != nil {
                        Text(PurchaseText.paid(item, home: home)).font(.subheadline.monospacedDigit())
                            .foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                chips
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var chips: some View {
        // With source badges, the card drops "No account for this card": the sheet says it instead.
        let list = Self.chips(facts, showsOutcome: showsOutcome).filter {
            !(showsSources && $0.title == "No account for this card")
        }
        let sources = showsSources && !showsOutcome ? PurchaseSources.sources(of: facts.item) : []
        let merged = sources.count > 1
        if !list.isEmpty || !sources.isEmpty {
            ChipFlow(spacing: 6) {
                ForEach(sources, id: \.idempotencyKey) { SourceBadge($0) }
                if merged, inPane { MergedLabel(count: sources.count, short: true).padding(.leading, 2) }
                ForEach(list, id: \.title) { $0 }
            }
            .padding(.top, 4)
        }
        if merged, !inPane {
            MergedLabel(count: sources.count)
                .padding(.top, 6)
                .accessibilityIdentifier("purchase.merged")
        }
    }

    static func chips(_ facts: PurchaseFacts, showsOutcome: Bool) -> [PurchaseChip] {
        if showsOutcome { return [PurchaseChip(title: PurchaseText.outcome(facts.item), tone: .neutral)] }
        var list: [PurchaseChip] = []
        if let first = facts.matches.first {
            if case .receipt = first {
                list.append(PurchaseChip(title: "Matches a receipt", symbol: "link", tone: .match))
            } else {
                list.append(PurchaseChip(title: "Matches an entry", symbol: "link", tone: .match))
            }
        }
        if facts.isLocal { list.append(PurchaseChip(title: "Not synced yet", symbol: "icloud.slash", tone: .pending)) }
        if facts.unmappedCard { list.append(PurchaseChip(title: "No account for this card", tone: .neutral)) }
        return list
    }
}
