public import PennyData
public import PennyDomain
import SwiftUI

/// What Ask Penny runs on (MAZ-298): the on-device model and whether it can be used. `live` is the
/// system model; Debug test controls replace it, because the simulator's model can't be scripted.
public struct AskEngine: Sendable {
    public var availability: @Sendable () -> AskAvailability
    public var model: any AskLanguageModel

    public init(availability: @escaping @Sendable () -> AskAvailability, model: any AskLanguageModel) {
        self.availability = availability
        self.model = model
    }

    public static var live: AskEngine {
        AskEngine(availability: { SystemAskModel.availability }, model: SystemAskModel())
    }
}

/// Ask Penny on Activity's search field (MAZ-298, the `*-ask-*` cards). Ask is a mode of the same
/// field: turning it on moves the typed text into the question and turning it off moves it back
/// to the search, so the question never reaches the server's search. Questions and answers are
/// kept only while Ask is on: never synced, logged or stored.
@MainActor
@Observable
final class AskModel {
    enum Phase: Equatable {
        /// The suggested questions (or, without the model, the only way to ask).
        case suggestions
        /// Penny is working out `question`; `query` is known for a suggested question.
        case working(question: String, query: AskQuery?)
        /// The model is looking into `question` (open-ended questions): the tool calls so far, in
        /// Penny's words, and the sentences already checked as the answer streams in. `open` for
        /// a question from "Ask anything", which shows the progress lines from the start.
        case investigating(question: String, open: Bool, steps: [AskStep], sentences: [AskSentence])
        case answered(question: String, outcome: AskOutcome)
    }

    private(set) var isOn = false
    /// The question in the field while Ask is on.
    var text = ""
    private(set) var phase: Phase = .suggestions
    private(set) var availability: AskAvailability = .available
    /// Bumped by every action the person takes in Ask, for its `.selection` haptic.
    private(set) var actionCount = 0
    @ObservationIgnored let engine: AskEngine
    @ObservationIgnored private var task: Task<Void, Never>?

    init(engine: AskEngine) {
        self.engine = engine
    }

    /// Whether the answer on screen lists `figure` under Based on.
    func shows(_ figure: AskFigure) -> Bool {
        guard case .answered(_, .reasoned(let reasoned)) = phase else { return false }
        return reasoned.figures.contains(figure)
    }

    /// An action in Ask that plays its `.selection` haptic (a figure tapped in an answer).
    func noteAction() { actionCount += 1 }

    /// Typed questions need the model; without it Ask offers the suggested questions only.
    var typesQuestions: Bool { availability == .available }

    /// The Ask button: on keeps the search's text as the question; off searches the question.
    func toggle(_ filters: inout ActivityFilters) {
        if isOn {
            turnOff(&filters)
        } else {
            availability = engine.availability()
            text = filters.query
            filters.query = ""
            phase = .suggestions
            isOn = true
            actionCount += 1
        }
    }

    /// Turns Ask off, searching what's in the field. Its question and answer are forgotten.
    func turnOff(_ filters: inout ActivityFilters, searching words: String? = nil) {
        guard isOn else { return }
        task?.cancel()
        task = nil
        filters.query = words ?? text
        text = ""
        phase = .suggestions
        isOn = false
        actionCount += 1
    }

    /// Ask is off each time Activity opens, and when the account or the demo ends.
    func reset() {
        task?.cancel()
        task = nil
        text = ""
        phase = .suggestions
        isOn = false
    }

    /// Typing without the model turns Ask off, so the text searches (`iphone-ask-unavailable`).
    func textChanged(_ filters: inout ActivityFilters) {
        guard isOn, !typesQuestions, !text.isEmpty else { return }
        turnOff(&filters)
    }

    /// Return in the field: asks the model, or does nothing without it.
    func submit(_ context: @escaping @MainActor (AskQuery?) async -> (AskLedger, AskFormat)) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isOn, typesQuestions, !question.isEmpty else { return }
        investigate(question, open: false, context: context)
    }

    /// An open-ended suggested question or follow-up: its text goes into the field and the model
    /// looks into it.
    func pick(_ question: AskOpenQuestion, context: @escaping @MainActor (AskQuery?) async -> (AskLedger, AskFormat)) {
        guard isOn, typesQuestions else { return }
        text = question.title
        actionCount += 1
        investigate(question.title, open: true, context: context)
    }

    /// Stop: ends the model's session and its pending tool calls. The question stays in the field
    /// to edit and ask again; the suggestions come back.
    func stop() {
        guard isOn, case .investigating = phase else { return }
        task?.cancel()
        task = nil
        phase = .suggestions
        actionCount += 1
    }

    private func investigate(
        _ question: String, open: Bool, context: @escaping @MainActor (AskQuery?) async -> (AskLedger, AskFormat)
    ) {
        task?.cancel()
        phase = .investigating(question: question, open: open, steps: [], sentences: [])
        let model = engine.model
        task = Task {
            let (ledger, format) = await context(nil)
            guard !Task.isCancelled else { return }
            let outcome = await AskService.investigate(
                question, ledger: ledger, format: format, model: model,
                events: { event in Task { @MainActor in self.received(event, for: question) } })
            guard !Task.isCancelled, isOn else { return }
            phase = .answered(question: question, outcome: outcome)
        }
    }

    /// A step or the sentences checked so far, while the question is still being looked into.
    private func received(_ event: AskEvent, for question: String) {
        guard case .investigating(question, let open, var steps, var sentences) = phase else { return }
        switch event {
        case .step(let step): steps.append(step)
        case .sentences(let checked): sentences = checked
        }
        phase = .investigating(question: question, open: open, steps: steps, sentences: sentences)
    }

    /// An answer from outside Ask (Siri's Open in Penny): Ask turns on showing it.
    func show(_ question: String, outcome: AskOutcome, filters: inout ActivityFilters) {
        task?.cancel()
        task = nil
        availability = engine.availability()
        filters.query = ""
        text = question
        isOn = true
        phase = .answered(question: question, outcome: outcome)
    }

    /// A suggested question or a follow-up: its text goes into the field and it's answered
    /// straight from its query, without the model.
    func pick(_ suggestion: AskSuggestion, context: @escaping @MainActor (AskQuery?) async -> (AskLedger, AskFormat)) {
        guard isOn else { return }
        text = suggestion.title
        actionCount += 1
        run(question: suggestion.title, query: suggestion.query, context: context) { ledger, format in
            AskService.answer(suggestion, ledger: ledger, format: format)
        }
    }

    private func run(
        question: String, query: AskQuery?, context: @escaping @MainActor (AskQuery?) async -> (AskLedger, AskFormat),
        answer: @escaping @MainActor (AskLedger, AskFormat) async -> AskOutcome
    ) {
        task?.cancel()
        phase = .working(question: question, query: query)
        task = Task {
            let (ledger, format) = await context(query)
            guard !Task.isCancelled else { return }
            let outcome = await answer(ledger, format)
            guard !Task.isCancelled, isOn else { return }
            phase = .answered(question: question, outcome: outcome)
        }
    }
}
