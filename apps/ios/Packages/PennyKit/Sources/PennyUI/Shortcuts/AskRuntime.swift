public import PennyData
public import PennyDomain

/// What the "Ask Penny" App Intent answers (MAZ-298).
public enum AskIntentOutcome: Sendable {
    case answer(AskAnswer, sentence: String, text: AskText)
    case cannotAnswer(String)
    /// An open-ended question's checked answer (`iphone-ask-siri-open`): Siri says the first
    /// sentence, and the snippet shows up to three figures it stands on.
    case reasoned(AskReasoned, question: String, currency: String)
    /// Advice or anything outside the person's entries.
    case outOfScope(String)
    /// Typed questions need the model, which isn't available on this device now.
    case unavailable

    /// What Siri says without the model (the cards' behavior, MAZ-298). A dialog at run time, not
    /// intent metadata.
    public static let outOfScopeDialog =
        "That's outside what I can answer. Penny can tell you about your own entries: what you spent, what changed and what repeats."

    public static let unavailableDialog =
        "Ask Penny needs Apple Intelligence for typed questions. Open Penny for suggested questions."
}

extension PennyRuntime {
    /// Answers `question` for the signed-in account, on this device: its ledger and the shared
    /// shares of this month and year (the server is asked for the periods only, never the
    /// question), with the on-device model. Throws the actions' refusals (signed out, the demo,
    /// storage locked).
    public func ask(_ question: String) async throws(ShortcutRefusal) -> AskIntentOutcome {
        let engine = askEngine
        guard engine.availability() == .available else { return .unavailable }
        let ledger = try await actions.ledgerForAsk()
        let today = CalendarDate(now())
        let shared = SharedProjectionModel(service: auth.client.map { APISharedProjection(client: $0) })
        await shared.refresh(MonthKey(today))
        await shared.refresh(year: today.year)
        // An open-ended question compares with last month, which may be last year.
        if let previous = MonthKey(today).shifted(by: -1), previous.year != today.year {
            await shared.refresh(previous)
        }
        let rows = shared.shares(currency: ledger.currency)
        let report = LedgerReport(ledger: ledger, shared: rows.recorded, sharedScheduled: rows.scheduled)
        let askLedger = AskLedger(report: report, today: today)
        let format = AskFormat(currency: ledger.currency.rawValue, today: today)
        let outcome = await AskService.investigate(question, ledger: askLedger, format: format, model: engine.model)
        switch outcome {
        case .answer(let answer, let sentence):
            return .answer(answer, sentence: sentence, text: AskText(ledger: askLedger, format: format))
        case .cannotAnswer:
            return .cannotAnswer("\(AskText.cannotAnswerTitle). \(AskText.cannotAnswer(question))")
        case .reasoned(let reasoned):
            // Open in Penny shows this same answer.
            AskHandoff.shared.keep(question, outcome: outcome)
            return .reasoned(reasoned, question: question, currency: ledger.currency.rawValue)
        case .outOfScope:
            return .outOfScope(AskIntentOutcome.outOfScopeDialog)
        }
    }
}
