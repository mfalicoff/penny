import AppIntents
import Foundation
import PennyData
import PennyDomain
import PennyUI
import SwiftUI

// Penny's App Intents (MAZ-291). They run in the app's process (no extension, no new entitlement)
// and do their work through `PennyRuntime.actions`, the same offline ledger and Shortcuts store
// the screens use. The Control Center and Action button control and Spotlight aren't designed yet,
// so there are none here.

/// A refusal as App Intents show it: the card's two lines (`iphone-siri-refusals`).
nonisolated struct ShortcutIntentError: Error, CustomLocalizedStringResourceConvertible {
    let refusal: ShortcutRefusal
    var localizedStringResource: LocalizedStringResource { "\(refusal.dialog)" }
}

/// The Apple Pay automation's action (Shortcuts › Automation › Transaction › Run Immediately):
/// keeps the purchase on this iPhone for the Inbox and says nothing. It never shows a sheet or
/// asks a question; the system's own Shortcuts banner is all the person sees. It uploads on the
/// next sync, and the same tap reported twice is kept once.
struct CapturePurchaseIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture purchase"
    static let description = IntentDescription(
        // No Apple product names in intent metadata (ITMS-90626); `ios.sh lint` checks it.
        "Saves a purchase to your Penny Inbox without asking anything. You review it later in Penny.",
        categoryName: "Inbox")
    static let openAppWhenRun = false

    // Merchant, Amount and Card are optional text. The Transaction automation gives its Amount as text with
    // the currency ("$12.34", "12,34 €") and may leave Merchant or Card empty. A required or typed
    // parameter it can't fill stays unset, and Run Immediately can't ask for it, so the action
    // ended before `perform` and saved nothing, with no error anywhere (MAZ-291). Penny reads
    // the text itself (`CaptureAmountText`) and reports what it can't use.
    @Parameter(title: "Merchant")
    var merchant: String?

    @Parameter(title: "Amount")
    var amount: String?

    @Parameter(title: "Card")
    var card: String?

    // The same Amount as a Currency value (MAZ-291), optional and under the action's "more"
    // section, so the automations already set up keep working unchanged. When Shortcuts fills it
    // with an amount, Penny uses it before the text, and no language's number format matters.
    @Parameter(title: "Amount as currency")
    var amountValue: IntentCurrencyAmount?

    @Dependency private var runtime: PennyRuntime

    static var parameterSummary: some ParameterSummary {
        Summary("Capture \(\.$amount) at \(\.$merchant)") {
            \.$card
            \.$amountValue
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        do throws(ShortcutRefusal) {
            try await runtime.capturePurchase(
                merchant: merchant, amount: amount, amountValue: amountValue?.amount,
                valueCurrency: amountValue?.currencyCode, card: card)
        } catch {
            throw ShortcutIntentError(refusal: error)
        }
        return .result()
    }
}

/// Siri's "Add an expense in Penny": adds a full entry right away (not to the Inbox), in the
/// ledger's currency, with the category and account rules of `ExpenseShortcutRules`.
struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expense"
    static let description = IntentDescription(
        "Adds an expense to Penny right away. Penny picks the category from your last entry with the same name.",
        categoryName: "Entries")
    static let openAppWhenRun = false

    @Parameter(title: "Name", requestValueDialog: "What did you buy?")
    var title: String

    @Parameter(title: "Amount", requestValueDialog: "How much was it?")
    var amount: Double

    @Parameter(title: "Category")
    var category: String?

    @Parameter(title: "Account")
    var account: String?

    @Parameter(title: "Card")
    var card: String?

    @Dependency private var runtime: PennyRuntime

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$amount) for \(\.$title)") {
            \.$category
            \.$account
            \.$card
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        do throws(ShortcutRefusal) {
            let added = try await runtime.actions.addExpense(
                title: title, amount: Decimal(amount), card: card, category: category, account: account)
            return .result(
                dialog: IntentDialog(stringLiteral: added.dialog),
                view: ShortcutExpenseSnippet(expense: added) {
                    Button(intent: UndoExpenseIntent(entryID: added.entry.id)) {
                        Text("Undo").frame(maxWidth: .infinity)
                    }
                    Button(intent: OpenInPennyIntent()) {
                        Text("Open in Penny").frame(maxWidth: .infinity)
                    }
                })
        } catch .duplicate(let kept?) {
            let ledger = runtime.sync.ledger
            return .result(
                dialog: IntentDialog(stringLiteral: ShortcutRefusal.duplicate(kept).dialog),
                view: ShortcutExpenseSnippet(
                    kept: kept, category: nil,
                    account: ledger?.accounts.first { $0.id == kept.accountId },
                    currency: ledger?.currency ?? .cad
                ) { EmptyView() })
        } catch {
            throw ShortcutIntentError(refusal: error)
        }
    }
}

/// The result card's Undo: removes the expense Siri just added.
struct UndoExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo the expense"
    static let isDiscoverable = false
    static let openAppWhenRun = false

    @Parameter(title: "Entry")
    var entryID: String

    @Dependency private var runtime: PennyRuntime

    init() {}

    init(entryID: String) {
        self.entryID = entryID
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        do throws(ShortcutRefusal) {
            try await runtime.actions.undoExpense(id: entryID)
        } catch {
            throw ShortcutIntentError(refusal: error)
        }
        return .result(dialog: "Removed it. Nothing was added.")
    }
}

/// The result card's Open in Penny: Activity, where the new expense is.
struct OpenInPennyIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Penny"
    // Listed in Shortcuts › Penny with Add expense and Capture purchase (`iphone-shortcuts-app-tile`).
    static let description = IntentDescription("Opens Penny on your entries.")
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        // `penny:///transactions` is Activity's existing route (the URL scheme is unchanged).
        .result(opensIntent: OpenURLIntent(URL(string: "penny:///transactions") ?? URL(filePath: "/")))
    }
}

/// Siri phrases. Capture purchase isn't one: it belongs in the Apple Pay automation.
struct PennyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddExpenseIntent(),
            phrases: [
                "Add an expense in \(.applicationName)",
                "Add expense in \(.applicationName)",
                "Log an expense in \(.applicationName)",
            ],
            shortTitle: "Add expense", systemImageName: "plus.circle")
    }

    static let shortcutTileColor: ShortcutTileColor = .orange
}
