public import PennyData
public import PennyDomain

/// What the "Ask Penny" App Intent answers (MAZ-298).
public enum AskIntentOutcome: Sendable {
    case answer(AskAnswer, sentence: String, text: AskText)
    case cannotAnswer(String)
    /// Typed questions need the model, which isn't available on this device now.
    case unavailable

    /// What Siri says without the model (the cards' behavior, MAZ-298). A dialog at run time, not
    /// intent metadata.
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
        let rows = shared.shares(currency: ledger.currency)
        let report = LedgerReport(ledger: ledger, shared: rows.recorded, sharedScheduled: rows.scheduled)
        let askLedger = AskLedger(report: report, today: today)
        let format = AskFormat(currency: ledger.currency.rawValue, today: today)
        switch await AskService.ask(question, ledger: askLedger, format: format, model: engine.model) {
        case .answer(let answer, let sentence):
            return .answer(answer, sentence: sentence, text: AskText(ledger: askLedger, format: format))
        case .cannotAnswer:
            return .cannotAnswer("\(AskText.cannotAnswerTitle). \(AskText.cannotAnswer(question))")
        }
    }
}
