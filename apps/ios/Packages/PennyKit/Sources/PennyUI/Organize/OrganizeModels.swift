import Foundation
import PennyData
import PennyDesign
import PennyDomain

/// How an organize form saves a change: `ShellModel.commit` in the app, or a test double. It
/// returns nil once the change is kept (offline included), otherwise the failure; a failure
/// changed nothing, so the form keeps the person's draft and shows it.
typealias LedgerCommit = (LedgerChange, ChangeSummary) async -> SaveFailure?

/// New record ids: random; any unique string up to 100 UTF-16 units is valid on the wire.
nonisolated enum OrganizeID {
    static func make() -> String { UUID().uuidString.lowercased() }
}

// MARK: Accounts

/// The account form (`account-form` and `account-edit` cards). It holds the draft, so a failed
/// save keeps what was typed, and it creates the id once, so Try again never adds a second
/// account. Presented from Accounts or inline from another form (`AccountFormSheet`).
@MainActor
@Observable
final class AccountFormModel {
    let original: PaymentAccount?
    let id: String
    var name: String
    var type: AccountType
    /// The account that "Move and remove" moves this one's entries and schedules to.
    var moveTo: String?
    private(set) var failure: SaveFailure?
    private(set) var isSaving = false

    init(account: PaymentAccount? = nil, type: AccountType = .bank, makeID: () -> String = OrganizeID.make) {
        original = account
        id = account?.id ?? makeID()
        name = account?.name ?? ""
        self.type = account?.type ?? type
    }

    var isNew: Bool { original == nil }
    var title: String { isNew ? "New account" : "Edit account" }
    var canSave: Bool { !isSaving && !PaymentAccount(id: id, name: name, type: type).trimmed().name.isEmpty }

    /// Saves the draft. Returns the stored account (name trimmed), or nil with `failure` set.
    func save(with commit: LedgerCommit) async -> PaymentAccount? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        let account = PaymentAccount(id: id, name: name, type: type).trimmed()
        let summary = ChangeSummary(title: isNew ? "Account added" : "Account updated", detail: account.name)
        failure = await commit(.saveAccount(account, original: original), summary)
        return failure == nil ? account : nil
    }

    /// Removes the account as it was opened. The ledger rule refuses while entries or
    /// schedules use it, and when it changed on another device since.
    func remove(with commit: LedgerCommit) async -> Bool {
        guard let original, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        failure = await commit(
            .saveAccount(original, original: original, remove: true),
            ChangeSummary(title: "Account removed", detail: original.name))
        return failure == nil
    }

    /// Moves every entry and schedule that uses the account to `moveTo`, then removes the
    /// account, in one change (`LedgerChange.moveAccountAndRemove`).
    func moveAndRemove(in ledger: Ledger, with commit: LedgerCommit) async -> Bool {
        guard let original, let target = moveTo.flatMap(ledger.account(id:)), !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        failure = await commit(
            .moveAccountAndRemove(original, to: target),
            ChangeSummary(title: "Account removed", detail: "\(original.name), moved to \(target.name)"))
        return failure == nil
    }

    /// The accounts "Move them to" offers: every other account.
    func moveTargets(in ledger: Ledger) -> [PaymentAccount] { ledger.accounts.filter { $0.id != id } }

    /// What uses the account, and what to do about it: "Visa is used by 31 entries and 3
    /// schedules." with a place to move them, or how to make one. Nil while nothing uses it.
    static func removalNote(name: String, usage: RecordUsage, canMove: Bool) -> String? {
        guard usage.isInUse else { return nil }
        let note = "\(name) is used by \(OrganizeText.uses(usage))."
        return canMove ? note : "\(note) Add another account first, then move them there."
    }
}

// MARK: Categories

/// The category form (`category-form` card): name, kind, a palette color and an icon. The kind
/// can change only while nothing uses the category (`LedgerRuleError.categoryKindInUse`).
@MainActor
@Observable
final class CategoryFormModel {
    let original: LedgerCategory?
    let id: String
    var name: String
    var kind: EntryKind
    /// The stored `#RRGGBB`. An untouched color is saved back unchanged, even one outside
    /// the form's palette.
    var color: String
    /// The stored Ionicons name.
    var icon: String
    /// The category that "Move and remove" moves this one's entries and schedules to.
    var moveTo: String?
    private(set) var failure: SaveFailure?
    private(set) var isSaving = false

    init(
        category: LedgerCategory? = nil, kind: EntryKind = .expense, name suggestedName: String = "",
        lockKind: Bool = false, makeID: () -> String = OrganizeID.make
    ) {
        kindFixed = lockKind
        original = category
        id = category?.id ?? makeID()
        name = category?.name ?? suggestedName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.kind = category?.kind ?? kind
        color = category?.color ?? CategoryStyle.hex(CategoryStyle.pickerColors[0])
        icon = category?.icon ?? "pricetag-outline"
    }

    /// Created inline for a draft of one kind (an entry or a schedule): the kind must match it.
    let kindFixed: Bool

    var isNew: Bool { original == nil }
    var title: String { isNew ? "New category" : "Edit category" }
    var draft: LedgerCategory { LedgerCategory(id: id, name: name, icon: icon, color: color, kind: kind) }
    var canSave: Bool { !isSaving && !draft.trimmed().name.isEmpty }
    var paletteColor: CategoryColor { CategoryStyle.color(forCategoryID: id, hex: color) }

    func choose(_ color: CategoryColor) { self.color = CategoryStyle.hex(color) }

    /// A new category, or one nothing uses, can change kind, unless it is created for a draft.
    func canChangeKind(in ledger: Ledger) -> Bool {
        !kindFixed && (isNew || !ledger.usage(ofCategory: id).isInUse)
    }

    func save(with commit: LedgerCommit) async -> LedgerCategory? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        let category = draft.trimmed()
        let summary = ChangeSummary(title: isNew ? "Category added" : "Category updated", detail: category.name)
        failure = await commit(.saveCategory(category, original: original), summary)
        return failure == nil ? category : nil
    }

    func remove(with commit: LedgerCommit) async -> Bool {
        guard let original, !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        failure = await commit(
            .saveCategory(original, original: original, remove: true),
            ChangeSummary(title: "Category removed", detail: original.name))
        return failure == nil
    }

    /// The counterpart of `AccountFormModel.moveAndRemove`: the target has the category's kind.
    func moveAndRemove(in ledger: Ledger, with commit: LedgerCommit) async -> Bool {
        guard let original, let target = moveTo.flatMap(ledger.category(id:)), !isSaving else { return false }
        isSaving = true
        defer { isSaving = false }
        failure = await commit(
            .moveCategoryAndRemove(original, to: target),
            ChangeSummary(title: "Category removed", detail: "\(original.name), moved to \(target.name)"))
        return failure == nil
    }

    /// The categories "Move them to" offers: the others of the category's stored kind.
    func moveTargets(in ledger: Ledger) -> [LedgerCategory] {
        let kind = original?.kind ?? kind
        return ledger.categories.filter { $0.id != id && $0.kind == kind }
    }

    static func removalNote(name: String, usage: RecordUsage, canMove: Bool) -> String? {
        guard usage.isInUse else { return nil }
        let note = "\(name) is used by \(OrganizeText.uses(usage))."
        return canMove ? note : "\(note) Add another category of this kind first, then move them there."
    }
}

// MARK: Move and remove

extension LedgerChange {
    /// Moves every entry and schedule from `account` to `target`, then removes `account`,
    /// in one change: both happen or neither does (the web's `moveAccountAndRemove`). The
    /// removal still goes through `saveAccount`, so an account changed on another device, or a
    /// target removed there, is refused instead of overwritten.
    static func moveAccountAndRemove(_ account: PaymentAccount, to target: PaymentAccount) -> LedgerChange {
        LedgerChange { (ledger) throws(LedgerRuleError) in
            guard target.id != account.id, ledger.account(id: target.id) != nil else { throw .accountRemoved }
            var next = ledger
            next.transactions = ledger.transactions.map { entry in
                guard entry.accountId == account.id else { return entry }
                var entry = entry
                entry.accountId = target.id
                return entry
            }
            next.recurring = ledger.recurring.map { rule in
                guard rule.accountId == account.id else { return rule }
                var rule = rule
                rule.accountId = target.id
                return rule
            }
            return try LedgerChange.saveAccount(account, original: account, remove: true).apply(to: next)
        }
    }

    /// The category counterpart of `moveAccountAndRemove`; the target must have the same kind.
    static func moveCategoryAndRemove(_ category: LedgerCategory, to target: LedgerCategory) -> LedgerChange {
        LedgerChange { (ledger) throws(LedgerRuleError) in
            guard target.id != category.id,
                ledger.categories.contains(where: { $0.id == target.id && $0.kind == category.kind })
            else { throw .categoryRemoved }
            var next = ledger
            next.transactions = ledger.transactions.map { entry in
                guard entry.categoryId == category.id else { return entry }
                var entry = entry
                entry.categoryId = target.id
                return entry
            }
            next.recurring = ledger.recurring.map { rule in
                guard rule.categoryId == category.id else { return rule }
                var rule = rule
                rule.categoryId = target.id
                return rule
            }
            return try LedgerChange.saveCategory(category, original: category, remove: true).apply(to: next)
        }
    }
}

// MARK: Schedules

/// The schedule form (`edit-schedule`, and a new schedule from Recurring). Editing changes the
/// rule only: entries it already recorded keep their own values, and moving the next date
/// re-anchors it (`EntryDraft.buildSchedule`). A new schedule records its first date as an
/// entry and starts the rule after it, like a repeating entry from Add entry.
@MainActor
@Observable
final class ScheduleFormModel {
    let original: RecurringRule?
    /// The suggestion this form accepts (MAZ-290): the form opens filled in from it, and saving adds
    /// one schedule (`LedgerChange.acceptSuggestion`) that records nothing before its first date.
    let suggestion: RecurringSuggestion?
    /// The ledger's home currency: rules are typed and stored in its minor units (contract 2.7.0).
    let home: Currency
    var draft: EntryDraft
    private(set) var failure: SaveFailure?
    private(set) var isSaving = false
    @ObservationIgnored private let entryID: String
    @ObservationIgnored private let ruleID: String

    init(rule: RecurringRule, home: Currency) {
        original = rule
        suggestion = nil
        self.home = home
        draft = EntryDraft(schedule: rule, home: home)
        entryID = rule.id
        ruleID = rule.id
    }

    init(
        today: CalendarDate, categories: [LedgerCategory], home: Currency, makeID: () -> String = OrganizeID.make
    ) {
        original = nil
        self.home = home
        draft = .newSchedule(today: today, categories: categories)
        suggestion = nil
        entryID = makeID()
        ruleID = makeID()
    }

    init(suggestion: RecurringSuggestion, home: Currency, makeID: () -> String = OrganizeID.make) {
        original = nil
        self.suggestion = suggestion
        self.home = home
        let id = makeID()
        draft = EntryDraft(schedule: RecurringSuggestions.rule(for: suggestion, id: id), home: home)
        entryID = id
        ruleID = id
    }

    var isNew: Bool { original == nil }
    var title: String { isNew ? "New schedule" : "Edit schedule" }

    /// The draft's date as a day, or nil while it isn't one.
    var date: CalendarDate? {
        get { CalendarDate.ledgerDate(draft.date) }
        set { if let newValue { draft.date = newValue.description } }
    }

    func setKind(_ kind: EntryKind, categories: [LedgerCategory]) {
        draft.switchKind(to: kind, categories: categories)
    }

    /// An account created inline from this form: select it, keep everything else.
    func accountCreated(_ account: PaymentAccount) { draft.accountId = account.id }

    /// A category created inline: select it when it fits the draft's kind.
    func categoryCreated(_ category: LedgerCategory) {
        if category.kind == draft.kind { draft.categoryId = category.id }
    }

    /// Validates and saves. Returns the saved rule, or nil with `failure` set and the draft kept.
    func save(categories: [LedgerCategory], with commit: LedgerCommit) async -> RecurringRule? {
        guard !isSaving else { return nil }
        isSaving = true
        defer { isSaving = false }
        let change: LedgerChange
        let rule: RecurringRule
        do throws(LedgerRuleError) {
            if let suggestion {
                // The suggested rule is the "original": the form's date is its first date, and a
                // moved date re-anchors it there (`EntryDraft.buildSchedule`).
                let suggested = RecurringSuggestions.rule(for: suggestion, id: ruleID)
                var built = try draft.buildSchedule(categories: categories, original: suggested, home: home)
                built.date = built.nextDate
                rule = built
                change = .acceptSuggestion(built)
            } else if let original {
                rule = try draft.buildSchedule(categories: categories, original: original, home: home)
                change = .saveSchedule(rule, original: original)
            } else {
                var ids = [entryID, ruleID].makeIterator()
                let built = try draft.build(
                    categories: categories, home: home, makeID: { ids.next() ?? OrganizeID.make() })
                guard let started = built.rule else { throw .chooseRepeat }
                rule = started
                change = .saveEntry(built.entry, rule: started)
            }
        } catch {
            failure = .rule(error)
            return nil
        }
        let summary = ChangeSummary(
            title: isNew ? "Schedule added" : "Schedule updated", detail: rule.title, kind: rule.kind,
            categoryId: rule.categoryId)
        failure = await commit(change, summary)
        return failure == nil ? rule : nil
    }
}

/// Pause, resume and remove, from a row's swipe actions or the schedule's page.
enum ScheduleActions {
    /// Pauses an active schedule or resumes a paused one. Resuming skips every date up to
    /// `today`: a pause never records the dates it covered.
    static func toggle(_ rule: RecurringRule, today: CalendarDate) -> (LedgerChange, ChangeSummary) {
        (
            .setScheduleActive(id: rule.id, active: !rule.active, today: today),
            ChangeSummary(title: rule.active ? "Schedule paused" : "Schedule resumed", detail: rule.title)
        )
    }

    /// Removes the schedule. Entries it already recorded stay in Activity.
    static func remove(_ rule: RecurringRule) -> (LedgerChange, ChangeSummary) {
        (.removeSchedule(id: rule.id), ChangeSummary(title: "Schedule removed", detail: rule.title))
    }

    static let removalMessage = "Future entries stop. Entries already recorded stay in your activity."
}

// MARK: Text

enum OrganizeText {
    static func kind(_ kind: EntryKind) -> String {
        switch kind {
        case .expense: "Expense"
        case .income: "Income"
        case .investment: "Investment"
        }
    }

    static func kindPlural(_ kind: EntryKind) -> String {
        switch kind {
        case .expense: "Expenses"
        case .income: "Income"
        case .investment: "Investments"
        }
    }

    /// The account type's label.
    static func accountType(_ type: AccountType) -> String {
        switch type {
        case .bank: "Bank account"
        case .credit: "Credit card"
        case .cash: "Cash"
        case .other: "Other"
        }
    }

    static func accountSymbol(_ type: AccountType) -> String {
        switch type {
        case .bank: "wallet.bifold"
        case .credit: "creditcard"
        case .cash: "banknote"
        case .other: "ellipsis"
        }
    }

    static func count(_ value: Int, _ singular: String, _ plural: String) -> String {
        value == 1 ? "1 \(singular)" : "\(value) \(plural)"
    }

    /// "31 entries and 3 schedules", "1 entry", "2 schedules".
    static func uses(_ usage: RecordUsage) -> String {
        var parts: [String] = []
        if usage.entries > 0 { parts.append(count(usage.entries, "entry", "entries")) }
        if usage.schedules > 0 { parts.append(count(usage.schedules, "schedule", "schedules")) }
        return parts.joined(separator: " and ")
    }

    /// An account row's detail: "Credit card · 31 entries, 3 schedules" or "· not used yet".
    /// Never a balance: Penny doesn't connect to banks.
    static func accountDetail(_ account: PaymentAccount, usage: RecordUsage) -> String {
        var parts: [String] = []
        if usage.entries > 0 { parts.append(count(usage.entries, "entry", "entries")) }
        if usage.schedules > 0 { parts.append(count(usage.schedules, "schedule", "schedules")) }
        let use = parts.isEmpty ? "not used yet" : parts.joined(separator: ", ")
        return "\(accountType(account.type)) · \(use)"
    }

    static func categoryDetail(_ usage: RecordUsage) -> String {
        guard usage.isInUse else { return "Not used yet" }
        var text = count(usage.entries, "entry", "entries")
        if usage.schedules > 0 { text += ", " + count(usage.schedules, "schedule", "schedules") }
        return text
    }
}

/// Schedule wording for rows and the schedule page.
enum ScheduleText {
    static func frequency(_ frequency: RecurrenceFrequency) -> String {
        switch frequency {
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }

    /// "Every month on the 18th". A rule anchored after the 28th says what happens in shorter
    /// months; weekly rules name the weekday and yearly rules the date.
    static func cadence(_ rule: RecurringRule) -> String {
        switch rule.frequency {
        case .weekly:
            return "Every week on \(weekday(rule.nextDate))"
        case .monthly:
            let day = "Every month on the \(ordinal(rule.anchorDay))"
            return rule.anchorDay > 28 ? "\(day), or the last day of shorter months" : day
        case .yearly:
            let day = "Every year on \(monthName(rule.nextDate.month).prefix(3)) \(rule.anchorDay)"
            return rule.anchorDay > 28 ? "\(day), or the month's last day" : day
        }
    }

    /// A row's detail: "Monthly · next Nov 15 · Visa", or "Paused · monthly · Visa".
    static func row(_ rule: RecurringRule, account: PaymentAccount?, today: CalendarDate) -> String {
        guard let account else { return timing(rule, today: today) }
        return "\(timing(rule, today: today)) · \(account.name)"
    }

    /// The part of a row's detail before the account: "Monthly · next Nov 15", or "Paused ·
    /// monthly". A yearly schedule within its Renews soon window says "Yearly · renews Thu, Nov
    /// 12" (MAZ-290). The row puts the account on its own line when both don't fit.
    static func timing(_ rule: RecurringRule, today: CalendarDate) -> String {
        let parts =
            rule.active
            ? [frequency(rule.frequency), next(rule, today: today)]
            : ["Paused", frequency(rule.frequency).lowercased()]
        return parts.joined(separator: " · ")
    }

    /// "next Nov 15", or "renews Thu, Nov 12" while a yearly schedule renews soon.
    private static func next(_ rule: RecurringRule, today: CalendarDate) -> String {
        guard Renewal.isSoon(rule, today: today) else { return "next \(DayText.short(rule.nextDate, today: today))" }
        let day = DayText.date(rule.nextDate).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        return "renews \(day)"
    }

    /// A row's tile symbol: the entry rows' (`EntryText.tileSymbol`), with the repeat icon for an
    /// expense whose category is missing.
    static func tileSymbol(_ kind: EntryKind, category: LedgerCategory?) -> String {
        EntryText.tileSymbol(kind, category: category, fallback: "repeat")
    }

    /// A shared row's detail, with the household's name where a personal row has the account:
    /// "Monthly · next Nov 22 · Apartment", or "Paused · monthly · Apartment".
    static func sharedRow(_ schedule: SharedSchedule, today: CalendarDate) -> String {
        "\(sharedTiming(schedule, today: today)) · \(schedule.household.name)"
    }

    /// The part of a shared row's detail before the household's name: "Monthly · next Nov 22",
    /// or "Paused · monthly". The row puts the name on its own line when both don't fit.
    static func sharedTiming(_ schedule: SharedSchedule, today: CalendarDate) -> String {
        let rule = schedule.rule
        let cadence = RecurrenceFrequency(rawValue: rule.frequency).map(frequency) ?? rule.frequency
        guard rule.active else { return "Paused · \(cadence.lowercased())" }
        guard let next = schedule.nextDate else { return cadence }
        return "\(cadence) · next \(DayText.short(next, today: today))"
    }

    /// How a schedule's amount is signed on Recurring, paused or not: expenses with a minus,
    /// income with a plus, investments unsigned.
    static func sign(_ kind: EntryKind) -> MoneyMeaning {
        switch kind {
        case .expense: .expense
        case .income: .income
        case .investment: .investment
        }
    }

    /// "Today", "Tomorrow", "in 9 days".
    static func relative(_ date: CalendarDate, today: CalendarDate) -> String {
        switch date.days(since: today) {
        case 0: "Today"
        case 1: "Tomorrow"
        case let days where days > 1: "in \(days) days"
        default: "Past"
        }
    }

    static func meaning(_ rule: RecurringRule) -> MoneyMeaning {
        rule.active ? sign(rule.kind) : .neutral
    }

    static func ordinal(_ day: Int) -> String {
        let suffix =
            switch (day % 10, day % 100) {
            case (_, 11...13): "th"
            case (1, _): "st"
            case (2, _): "nd"
            case (3, _): "rd"
            default: "th"
            }
        return "\(day)\(suffix)"
    }

    static func monthName(_ month: Int) -> String {
        let names = [
            "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
            "November", "December",
        ]
        return names[(month - 1 + 12) % 12]
    }

    static func weekday(_ date: CalendarDate) -> String {
        ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][date.mondayBasedWeekday]
    }
}

extension LedgerCategory {
    /// The palette color this category is drawn with (`CategoryStyle.color(forCategoryID:hex:)`).
    var paletteColor: CategoryColor { CategoryStyle.color(forCategoryID: id, hex: color) }
}
