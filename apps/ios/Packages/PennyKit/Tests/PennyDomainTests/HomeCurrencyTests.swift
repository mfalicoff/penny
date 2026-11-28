import PennyDomain
import Testing

/// Any listed currency as the home currency (contract 2.7.0): the ledger currency holds every
/// code, and home amounts are typed, stored and reopened in its minor units (none for JPY, three
/// for KWD), as `entryAmounts` and the web's entry and schedule forms do.
@Suite("Home currency")
struct HomeCurrencyTests {
    static let categories = Ledger.defaultCategories
    static let yen = Currency(rawValue: "JPY")!
    static let dinar = Currency(rawValue: "KWD")!

    static func draft(
        amount: String, split: Money.SplitMode = .full, share: String = "", frequency: RecurrenceFrequency? = nil
    ) -> EntryDraft {
        EntryDraft(
            kind: .expense, title: "Cooking class", amount: amount, date: "2026-11-03", categoryId: "fun", split: split,
            shareInput: share, frequency: frequency)
    }

    @Test("whenTheCodeIsListed_Currency_ShouldHoldItAndRefuseAnythingElse")
    func codes() {
        #expect(Currency.allCases.count == Currencies.all.count)
        #expect(Currency(rawValue: "JPY")?.minorUnits == 0)
        #expect(Currency(rawValue: "KWD")?.minorUnits == 3)
        #expect(Currency.cad.minorUnits == 2 && Currency(rawValue: "CAD") == .cad)
        #expect(Currency(rawValue: "XXX") == nil)
        #expect(Currency(rawValue: "jpy") == nil)
        #expect(Currency(rawValue: "") == nil)
    }

    @Test("whenTheHomeIsYen_EntryEditor_ShouldParseWholeYenAndRefuseDecimals")
    func yenEditor() throws {
        let ledger = Ledger(currency: Self.yen, categories: Self.categories)
        var editor = EntryEditor(new: .expense, today: .day("2026-11-03"), ledger: ledger)
        editor.draft.title = "Ramen"
        editor.draft.categoryId = "fun"
        editor.draft.amount = "1240"
        editor.draft.split = .equal
        editor.draft.shareInput = "2"
        guard case .ready(let attempt) = editor.beginSave(in: ledger, makeID: { "e" }) else {
            Issue.record("a yen amount should save")
            return
        }
        #expect(attempt.entry.total == 1_240 && attempt.entry.share == 620 && attempt.entry.participants == 2)
        #expect(attempt.entry.originalCurrency == nil)

        var refused = EntryEditor(new: .expense, today: .day("2026-11-03"), ledger: ledger)
        refused.draft.title = "Ramen"
        refused.draft.categoryId = "fun"
        refused.draft.amount = "1240.50"
        guard case .invalid(let error) = refused.beginSave(in: ledger, makeID: { "e" }) else {
            Issue.record("yen has no decimals")
            return
        }
        #expect(error == .invalidCurrencyAmount(decimals: 0))
        #expect(error.message == "Enter a whole amount, with no decimal places.")
    }

    @Test("whenTheHomeIsDinar_Build_ShouldParseThreeDecimalsAndAnAmountSplitInFils")
    func dinarBuild() throws {
        let entry = try Self.draft(amount: "12.345", split: .amount, share: "1.5")
            .build(categories: Self.categories, home: Self.dinar) { "e" }.entry
        #expect(entry.total == 12_345 && entry.share == 1_500 && entry.participants == nil)
        let percent = try Self.draft(amount: "12.345", split: .percent, share: "33.33")
            .build(categories: Self.categories, home: Self.dinar) { "e" }.entry
        #expect(percent.share == 4_115, "the golden entryAmounts case")
        #expect(throws: LedgerRuleError.invalidCurrencyAmount(decimals: 3)) {
            try Self.draft(amount: "12.3456").build(categories: Self.categories, home: Self.dinar) { "e" }
        }
        #expect(throws: LedgerRuleError.shareExceedsTotal) {
            try Self.draft(amount: "1.000", split: .amount, share: "1.001")
                .build(categories: Self.categories, home: Self.dinar) { "e" }
        }
        // The same text in a two-decimal ledger is refused, as before.
        #expect(throws: LedgerRuleError.invalidAmount) {
            try Self.draft(amount: "12.345").build(categories: Self.categories, home: .cad) { "e" }
        }
    }

    @Test("whenARecordedHomeEntryReopens_EntryDraft_ShouldTypeItBackInTheHomeDecimals")
    func reopen() throws {
        let yen = LedgerEntry(
            id: "e", title: "Ramen", kind: .expense, total: 1_240, share: 400, categoryId: "fun",
            date: .day("2026-11-03"))
        let yenDraft = EntryDraft(editing: yen, home: Self.yen)
        #expect(yenDraft.amount == "1240" && yenDraft.split == .amount && yenDraft.shareInput == "400")
        #expect(try yenDraft.build(categories: Self.categories, editing: yen, home: Self.yen) { "x" }.entry == yen)
        let dinar = LedgerEntry(
            id: "d", title: "Tea", kind: .expense, total: 12_345, share: 12_345, categoryId: "fun",
            date: .day("2026-11-03"))
        let dinarDraft = EntryDraft(editing: dinar, home: Self.dinar)
        #expect(dinarDraft.amount == "12.345")
        #expect(
            try dinarDraft.build(categories: Self.categories, editing: dinar, home: Self.dinar) { "x" }.entry == dinar)
        var editor = EntryEditor(editing: yen, home: Self.yen)
        #expect(!editor.isDirty)
        #expect(editor.reviewLatest(yen) && editor.draft.amount == "1240", "a conflict reopens in yen too")
    }

    @Test("whenAHomeDraftIsTyped_PreviewShareAndKeypad_ShouldFollowTheHomeMinorUnits")
    func preview() {
        #expect(Self.draft(amount: "1240", split: .equal, share: "2").previewShare(home: Self.yen) == 620)
        #expect(Self.draft(amount: "1240.5").previewShare(home: Self.yen) == nil)
        #expect(Self.draft(amount: "12.345", split: .amount, share: "2").previewShare(home: Self.dinar) == 2_000)
        #expect(Self.draft(amount: "12").minorUnits(home: Self.yen) == 0)
        #expect(Self.draft(amount: "12").minorUnits(home: Self.dinar) == 3)
        #expect(AmountInput.placeholder(minorUnits: 0) == "0")
        #expect(AmountInput.placeholder(minorUnits: 2) == "0.00")
        #expect(AmountInput.placeholder(minorUnits: 3) == "0.000")
        // Moving a dinar draft to the home currency of a yen ledger is not possible, but moving a
        // foreign draft back home fits the home decimals.
        var draft = Self.draft(amount: "85.50")
        draft.currency = "EUR"
        draft.setCurrency("JPY", home: Self.yen)
        #expect(draft.currency == nil && draft.amount == "85")
    }

    @Test("whenTheHomeIsYenOrDinar_Schedules_ShouldRoundTripInTheHomeMinorUnits")
    func schedules() throws {
        let rule = RecurringRule(
            id: "r", title: "Rent", kind: .expense, total: 98_000, share: 49_000, participants: 2, categoryId: "fun",
            date: .day("2026-11-01"), note: "", frequency: .monthly, nextDate: .day("2026-12-01"), anchorDay: 1)
        let draft = EntryDraft(schedule: rule, home: Self.yen)
        #expect(draft.amount == "98000" && draft.split == .equal && draft.shareInput == "2")
        #expect(try draft.buildSchedule(categories: Self.categories, original: rule, home: Self.yen) == rule)
        var dinarRule = rule
        dinarRule.total = 250_500
        dinarRule.share = 100_000
        dinarRule.participants = nil
        let dinarDraft = EntryDraft(schedule: dinarRule, home: Self.dinar)
        #expect(dinarDraft.amount == "250.500" && dinarDraft.split == .amount && dinarDraft.shareInput == "100.000")
        #expect(
            try dinarDraft.buildSchedule(categories: Self.categories, original: dinarRule, home: Self.dinar)
                == dinarRule)
        // A new repeating yen entry starts its rule in yen.
        let started = try Self.draft(amount: "1500", frequency: .monthly)
            .build(categories: Self.categories, home: Self.yen) { "id" }
        #expect(started.rule?.total == 1_500 && started.entry.total == 1_500)
    }

    @Test("whenTheHomeIsYen_ChangeCurrency_ShouldBeAcceptedByTheLedgerRules")
    func changeCurrency() throws {
        let ledger = try LedgerChange.changeCurrency(Self.yen).apply(to: Ledger(categories: Self.categories))
        #expect(ledger.currency.rawValue == "JPY")
        #expect(ledger.violations.isEmpty)
    }
}
