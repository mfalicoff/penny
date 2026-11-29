import Foundation
import PennyDomain
import Testing

/// The Add expense control's quick add (MAZ-291, `iphone-control-quick-add`).
@Suite("Quick add")
struct QuickAddTests {
    static let today = CalendarDate.day("2026-11-09")
    static let wallet = PaymentAccount(id: "wallet", name: "Wallet", type: .cash)

    @Test("whenTheControlsLinkOpens_DeepLink_ShouldBeQuickAddAndOpenAddEntry")
    func link() throws {
        let url = try #require(URL(string: "penny:///entries/quick"))
        #expect(DeepLink(url: url) == .quickAdd)
        #expect(DeepLink(url: try #require(URL(string: "penny://entries/quick"))) == .quickAdd)
        #expect(DeepLink(url: try #require(URL(string: "penny:///entries/new"))) == .addEntry)
        var route = ShellRoute()
        route.open(.quickAdd)
        #expect(route.isAddEntryPresented)
    }

    @Test("whenQuickAddOpens_EntryEditor_ShouldStartAnExpenseOnTheMostUsedAccount")
    func defaultAccount() {
        let ledger = Ledger(
            accounts: [Sample.visa, Self.wallet],
            transactions: [
                Sample.entry("a", "2026-11-01", accountId: "wallet"),
                Sample.entry("b", "2026-11-02", accountId: "wallet"),
                Sample.entry("c", "2026-11-03", accountId: "visa"),
                Sample.entry("d", "2026-11-04", kind: .income, accountId: "visa"),
                Sample.entry("e", "2026-11-05", kind: .income, accountId: "visa"),
            ])
        var editor = EntryEditor(new: .income, today: Self.today, ledger: ledger)
        editor.startQuickAdd(ledger: ledger)
        #expect(editor.draft.kind == .expense)
        #expect(editor.draft.accountId == "wallet")
        #expect(editor.draft.amount.isEmpty)
        #expect(editor.draft.date == "2026-11-09")
        #expect(!editor.isDirty)
        #expect(EntryEditor.defaultAccount(in: Ledger(accounts: [Sample.visa, Self.wallet])) == "visa")
        #expect(EntryEditor.defaultAccount(in: Ledger()) == nil)
    }

    @Test("whenADraftWasAlreadyTyped_QuickAdd_ShouldLeaveItAlone")
    func keepsTyped() {
        let ledger = Ledger(accounts: [Sample.visa])
        var editor = EntryEditor(new: .expense, today: Self.today, ledger: ledger)
        editor.draft.amount = "12"
        editor.startQuickAdd(ledger: ledger)
        #expect(editor.draft.accountId == nil)
    }
}
