import AppIntents
import Foundation

/// The Add expense control's action (MAZ-291, `PennyWidgets/AddExpenseControl.swift` declares the
/// same intent for the control): opens Penny on quick add, the expense form with the amount at
/// zero, today, the default account and Just me (`DeepLink.quickAdd`).
struct OpenQuickAddIntent: AppIntent {
    static let title: LocalizedStringResource = "Add expense"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        // `penny:///entries/quick`: the URL scheme is unchanged; this is a new route on it.
        .result(opensIntent: OpenURLIntent(URL(string: "penny:///entries/quick") ?? URL(filePath: "/")))
    }
}
