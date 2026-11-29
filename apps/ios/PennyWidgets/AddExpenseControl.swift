import AppIntents
import PennyDomain
import SwiftUI
import WidgetKit

/// The Add expense control (MAZ-291, `iphone-control-center`, `iphone-control-lock-screen`,
/// `iphone-control-action-button`): Penny's symbol `penny.add-expense`, titled Add expense. It
/// opens Penny on quick add (`iphone-control-quick-add`). Its kind is new and frozen once
/// released (`AppIdentity.addExpenseControlKind`); the widgets' kinds don't change.
struct AddExpenseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: AppIdentity.addExpenseControlKind) {
            ControlWidgetButton(action: OpenQuickAddIntent()) {
                Label("Add expense", image: "penny.add-expense")
            }
        }
        .displayName("Add expense")
        .description("Opens Penny on a new expense.")
    }
}

/// The control's action. The same intent is declared in the app (`Penny/Intents`), where it runs:
/// it opens Penny, so the system launches the app (after Face ID on a locked iPhone).
struct OpenQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expense"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        .result(opensIntent: OpenURLIntent(URL(string: "penny:///entries/quick") ?? URL(filePath: "/")))
    }
}
