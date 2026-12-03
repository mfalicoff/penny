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

/// The app a notification came from, as Capture from notification's Source (MAZ-297).
enum NotificationSourceOption: String, AppEnum {
    case wallet, wealthsimple, other

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Source"
    static let caseDisplayRepresentations: [NotificationSourceOption: DisplayRepresentation] = [
        .wallet: "Wallet",
        .wealthsimple: "Wealthsimple",
        .other: "Other app",
    ]

    var source: NotificationSource {
        switch self {
        case .wallet: .wallet
        case .wealthsimple: .wealthsimple
        case .other: .other
        }
    }
}

/// The App Notification automation's action (iOS 27: Shortcuts › Automation › App Notification ›
/// Run Immediately, MAZ-297): reads a purchase notification from Wallet, Wealthsimple or another
/// card app and keeps it for the Inbox, saying nothing, like Capture purchase. A refund, a
/// decline, a payment or a text with no amount is skipped and listed in Settings › Shortcuts ›
/// Skipped notifications, with its text, on this device only. It works offline, and the same
/// notification is kept once; the same purchase reported by two apps becomes one draft.
struct CaptureNotificationIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture from notification"
    static let description = IntentDescription(
        // No Apple product names in intent metadata (ITMS-90626); `ios.sh lint` checks it.
        "Saves a purchase from a card or bank notification to your Penny Inbox without asking anything. Pass the notification's Title, Subtitle and Body.",
        categoryName: "Inbox")
    static let openAppWhenRun = false

    @Parameter(title: "Source", default: .wallet)
    var source: NotificationSourceOption

    // Optional text, like Capture purchase's: a parameter the automation leaves unset can't be
    // asked for with Run Immediately, and the action would end without saving anything.
    @Parameter(title: "Title")
    var notificationTitle: String?

    @Parameter(title: "Subtitle")
    var subtitle: String?

    @Parameter(title: "Body")
    var body: String?

    /// The other app's name ("Amex"), shown on the draft's badge and used as its card.
    @Parameter(title: "App name")
    var app: String?

    @Dependency private var runtime: PennyRuntime

    static var parameterSummary: some ParameterSummary {
        When(\.$source, .equalTo, NotificationSourceOption.other) {
            Summary("Capture from \(\.$source) \(\.$app)") {
                \.$notificationTitle
                \.$subtitle
                \.$body
            }
        } otherwise: {
            Summary("Capture from \(\.$source)") {
                \.$notificationTitle
                \.$subtitle
                \.$body
            }
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        do throws(ShortcutRefusal) {
            try await runtime.captureNotification(
                title: notificationTitle, subtitle: subtitle, body: body, source: source.source, app: app)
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
        // Ask Penny (MAZ-298). A phrase can't carry free text, so Siri asks for the question.
        AppShortcut(
            intent: AskPennyIntent(),
            phrases: [
                "Ask \(.applicationName)",
                "Ask \(.applicationName) a question",
                "Ask \(.applicationName) about my spending",
            ],
            shortTitle: "Ask Penny", systemImageName: "sparkles")
    }

    static let shortcutTileColor: ShortcutTileColor = .orange
}
