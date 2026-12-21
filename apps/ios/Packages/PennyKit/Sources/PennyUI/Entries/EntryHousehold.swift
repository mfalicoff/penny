import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// What Add entry carries when a new expense moves between the personal ledger and a household,
/// so choosing where it goes never loses what was typed. The category travels by name (shared
/// expenses store it by value, personal entries by the ledger's id); the account only while the
/// viewer pays.
struct EntryHandoff: Equatable {
    /// The amount as the keypad types it ("12.5": a dot, whatever the locale).
    var amount: String
    var title: String
    var date: CalendarDate?
    var categoryName: String?
    var accountId: String?
    var note: String
    /// An uploaded receipt: both forms link one, so switching keeps it (MAZ-256).
    var receipt: ReceiptReference?
    /// The kind the personal form opens on (Expense, unless Income or Investment was chosen).
    var kind: EntryKind = .expense
    /// The Split view's choice for a household: who paid, the shares, and the currency paid with
    /// its rate (`SplitModel.householdDraft`). Applied to that household's form only.
    var shared: SharedExpenseDraft?
    /// The Split view's choice for Just me: the mode and its head count, amount or percentage.
    var personal: PersonalSplit?

    struct PersonalSplit: Equatable {
        var mode: Money.SplitMode
        var input: String
    }

    init(_ draft: EntryDraft, ledger: Ledger) {
        amount = draft.amount
        title = draft.title
        date = CalendarDate.ledgerDate(draft.date)
        categoryName = ledger.category(id: draft.categoryId)?.name
        accountId = draft.accountId
        note = draft.note
        receipt = draft.receipt
    }

    init(_ draft: SharedExpenseDraft, viewerId: String?, kind: EntryKind = .expense) {
        amount = draft.amountText.replacingOccurrences(of: ",", with: ".")
        title = draft.title
        date = draft.date
        categoryName = draft.category.name
        accountId = draft.payerId == viewerId ? draft.accountId : nil
        note = draft.note
        receipt = draft.receipt
        self.kind = kind
    }

    /// Fills a new shared expense paid by the viewer.
    func apply(to draft: inout SharedExpenseDraft, ledger: Ledger?) {
        draft.amountText = amount
        draft.title = title
        if let date { draft.date = date }
        if let name = categoryName,
            let category = ledger?.categories.first(where: { $0.kind == .expense && $0.name == name })
        {
            draft.category = WireSharedCategory(category)
        }
        if let accountId, ledger?.account(id: accountId) != nil { draft.accountId = accountId }
        draft.note = note
        draft.receipt = receipt
        guard let shared, shared.householdId == draft.householdId else { return }
        if let paid = shared.paidCurrency {
            draft.setPaidCurrency(paid)
            if let rate = shared.rate {
                draft.applyRate(RateChoice(rate: rate, status: shared.rateStatus ?? .edited, date: shared.rateDate))
            }
        }
        // Someone else paid: your account isn't on it.
        if shared.payerId != draft.payerId, shared.accountId == nil { draft.accountId = nil }
        draft.payerId = shared.payerId
        draft.mode = shared.mode
        draft.exactTexts = shared.exactTexts
        draft.percentTexts = shared.percentTexts
    }

    /// Fills a new personal entry of `kind`.
    func apply(to editor: inout EntryEditor, ledger: Ledger) {
        if kind != editor.draft.kind { editor.setKind(kind, ledger: ledger) }
        editor.draft.amount = amount
        editor.draft.title = title
        if let date { editor.draft.date = date.description }
        if let name = categoryName,
            let category = ledger.categories.first(where: { $0.kind == kind && $0.name == name })
        {
            editor.draft.categoryId = category.id
        }
        if let accountId, ledger.account(id: accountId) != nil { editor.draft.accountId = accountId }
        editor.draft.note = note
        if kind == .expense { editor.draft.receipt = receipt }
        if kind == .expense, let personal {
            editor.draft.split = personal.mode
            editor.draft.shareInput = personal.input
        }
    }
}

/// Add entry's choice of where a new expense goes: Personal (`nil`) or a household. It is made
/// in the Split view (`SplitPage`, Add to), from the personal form and the shared one alike.
struct EntryScope {
    /// The households and shared trips the account belongs to.
    let households: [WireHousehold]
    /// The household the form is for, or nil for a personal entry.
    let current: String?
    let choose: (_ householdId: String?, _ handoff: EntryHandoff) -> Void

    /// The shared trips among `households`, the latest start first (More details › Trip).
    var sharedTrips: [WireHousehold] {
        households.filter { $0.trip != nil }.sorted {
            ($0.trip?.startDate ?? "", $1.name) > ($1.trip?.startDate ?? "", $0.name)
        }
    }

    func name(of id: String?) -> String {
        guard let id else { return "Personal" }
        return households.first { $0.id == id }?.name ?? "Shared"
    }
}
