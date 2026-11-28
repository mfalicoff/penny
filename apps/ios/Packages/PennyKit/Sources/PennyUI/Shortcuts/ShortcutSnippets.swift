public import PennyData
import PennyDesign
public import PennyDomain
public import SwiftUI

/// Siri's result card (`iphone-siri-added`, MAZ-291): the expense it added as an entry row, then
/// Undo and Open in Penny, which the app target passes in as intent buttons. The dialog above it
/// ("Added Coffee to Food & drinks.") is Siri's, from `ShortcutExpense.dialog`.
public struct ShortcutExpenseSnippet<Actions: View>: View {
    private let entry: LedgerEntry
    private let category: LedgerCategory?
    private let account: PaymentAccount?
    private let currency: Currency
    private let today: CalendarDate
    private let showsCategory: Bool
    private let actions: Actions

    public init(
        expense: ShortcutExpense, today: CalendarDate = CalendarDate(Date()), @ViewBuilder actions: () -> Actions
    ) {
        entry = expense.entry
        category = expense.category
        account = expense.account
        currency = expense.currency
        self.today = today
        showsCategory = true
        self.actions = actions()
    }

    /// The duplicate refusal's row: the entry Penny kept ("Today · Visa").
    public init(
        kept entry: LedgerEntry, category: LedgerCategory?, account: PaymentAccount?, currency: Currency,
        today: CalendarDate = CalendarDate(Date()), @ViewBuilder actions: () -> Actions
    ) {
        self.entry = entry
        self.category = category
        self.account = account
        self.currency = currency
        self.today = today
        showsCategory = false
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                CategoryIcon(
                    symbol: EntryText.tileSymbol(.expense, category: category),
                    color: EntryText.tileColor(.expense, category: category, id: entry.categoryId))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: entry.title).font(.callout.weight(.semibold)).lineLimit(1)
                    Text(
                        verbatim: ShortcutText.meta(
                            entry, category: showsCategory ? category : nil, account: account, today: today)
                    )
                    .font(.footnote).foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                }
                Spacer(minLength: 8)
                MoneyText(
                    entry.total, meaning: .expense, currency: currency.rawValue, style: .callout.weight(.semibold))
            }
            .padding(12)
            .background(PennyColor.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) { actions }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(PennyColor.label)
        }
        .padding(.vertical, 4)
    }
}

/// Words of the Siri snippets, decided without a view.
public enum ShortcutText {
    /// "Today · Food & drinks · Visa"; the duplicate's row leaves out the category ("Today · Visa").
    public static func meta(
        _ entry: LedgerEntry, category: LedgerCategory?, account: PaymentAccount?, today: CalendarDate
    ) -> String {
        return [DayText.short(entry.date, today: today), category?.name, account?.name].compactMap { $0 }.joined(
            separator: " · ")
    }
}
