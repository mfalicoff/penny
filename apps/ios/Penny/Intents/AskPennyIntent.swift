import AppIntents
import Foundation
import PennyData
import PennyDomain
import PennyUI
import SwiftUI

// Ask Penny (MAZ-298) for Siri, Shortcuts and Spotlight: the question goes to the on-device model
// with Penny's query tools, in the app's process; Penny computes every amount. Nothing leaves the
// device but the periods the shared projection is read for, and nothing is logged.

/// "Ask Penny": answers a question about the person's spending with a sentence (the dialog) and
/// the result snippet (`iphone-ask-siri`). Without the on-device model it says so and offers
/// Penny's suggested questions.
struct AskPennyIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Penny"
    static let description = IntentDescription(
        // No Apple product names in intent metadata (ITMS-90626); `ios.sh lint` checks it.
        "Answers a question about your spending, such as how much you spent on food this month. Penny works out every number from your entries, and the question stays on this device.",
        categoryName: "Insights")
    static let openAppWhenRun = false

    @Parameter(title: "Question", requestValueDialog: "What would you like to know about your spending?")
    var question: String

    @Dependency private var runtime: PennyRuntime

    static var parameterSummary: some ParameterSummary {
        Summary("Ask Penny \(\.$question)")
    }

    init() {}

    init(question: String) {
        self.question = question
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let outcome: AskIntentOutcome
        do throws(ShortcutRefusal) {
            outcome = try await runtime.ask(question)
        } catch {
            throw ShortcutIntentError(refusal: error)
        }
        switch outcome {
        case .answer(let answer, let sentence, let text):
            let link = DeepLink.activityURL(answer.filters)?.absoluteString ?? ""
            return .result(
                dialog: IntentDialog(stringLiteral: sentence),
                view: AskSnippet(answer: answer, text: text) {
                    Button(intent: OpenPennyLinkIntent(link: link)) {
                        Text("Show in Activity").frame(maxWidth: .infinity)
                    }
                })
        case .reasoned(let reasoned, let question, let currency):
            // Siri speaks only the first sentence; Open in Penny shows the whole answer.
            let link = DeepLink.askURL(question: question)?.absoluteString ?? ""
            return .result(
                dialog: IntentDialog(stringLiteral: reasoned.sentences.first?.text ?? ""),
                view: AskReasonedSnippet(reasoned: reasoned, currency: currency, device: Self.device) {
                    Button(intent: OpenPennyLinkIntent(link: link)) {
                        Text("Open in Penny").frame(maxWidth: .infinity)
                    }
                })
        case .outOfScope(let words):
            return .result(
                dialog: IntentDialog(stringLiteral: words),
                view: AskSnippetActions {
                    Button(intent: OpenPennyLinkIntent(link: DeepLink.askURL?.absoluteString ?? "")) {
                        Text("Open Penny").frame(maxWidth: .infinity)
                    }
                })
        case .cannotAnswer(let words):
            return .result(
                dialog: IntentDialog(stringLiteral: words),
                view: AskSnippetActions {
                    Button(intent: OpenPennyLinkIntent(link: DeepLink.askURL?.absoluteString ?? "")) {
                        Text("Open Penny").frame(maxWidth: .infinity)
                    }
                })
        case .unavailable:
            return .result(
                dialog: IntentDialog(stringLiteral: AskIntentOutcome.unavailableDialog),
                view: AskSnippetActions {
                    Button(intent: OpenPennyLinkIntent(link: DeepLink.askURL?.absoluteString ?? "")) {
                        Text("Open Penny").frame(maxWidth: .infinity)
                    }
                })
        }
    }
}

extension AskPennyIntent {
    /// "iPhone" or "iPad", for "Checked against your entries, on this iPhone".
    @MainActor static var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
}

/// The snippet's buttons alone, for an answer Penny couldn't give.
struct AskSnippetActions<Actions: View>: View {
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) { actions() }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .tint(.primary)
            .padding(.vertical, 4)
    }
}

/// The snippet's Show in Activity and Open Penny: opens one of Penny's own `penny://` links.
struct OpenPennyLinkIntent: AppIntent {
    static let title: LocalizedStringResource = "Open in Penny"
    static let isDiscoverable = false
    static let openAppWhenRun = true

    @Parameter(title: "Link")
    var link: String

    init() {}

    init(link: String) {
        self.link = link
    }

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        // Only Penny's own links; anything else opens Activity.
        let url = URL(string: link).flatMap { DeepLink(url: $0) != nil ? $0 : nil }
        return .result(opensIntent: OpenURLIntent(url ?? URL(string: "penny:///transactions") ?? URL(filePath: "/")))
    }
}
