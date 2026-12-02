import Foundation
public import PennyDomain

/// Whether typed questions can use the on-device model, and if not, why (the fallback's note).
public enum AskAvailability: Hashable, Sendable {
    case available
    /// Apple Intelligence is off in Settings.
    case turnedOff
    /// This device can't run the model.
    case unsupported
    /// The model is still downloading or getting ready.
    case downloading
}

/// The model that turns a typed question into tool calls and one sentence (MAZ-298). The app uses
/// the on-device system model (`SystemAskModel`); tests use a stub that calls the toolbox
/// directly. It must call `toolbox.run` for every number it uses, and never send the question
/// anywhere.
public protocol AskLanguageModel: Sendable {
    func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String
}

/// What a question gets.
public enum AskOutcome: Hashable, Sendable {
    /// Penny's answer and the sentence above it.
    case answer(AskAnswer, sentence: String)
    /// No query could answer it (`iphone-ask-cant-answer`).
    case cannotAnswer
}

/// Asks a question (MAZ-298): the model chooses Penny's queries and phrases the answer; Penny
/// computes every amount. The model's sentence is used only when every number in it is one Penny
/// gave it; otherwise Penny's own sentence is shown. Suggested questions skip the model.
public enum AskService {
    /// The model's reply when no tool can answer.
    public static let cannotAnswerReply = "CANNOT_ANSWER"

    public static func ask(
        _ question: String, ledger: AskLedger, format: AskFormat, model: any AskLanguageModel,
        progress: @escaping @Sendable (AskQuery) -> Void = { _ in }
    ) async -> AskOutcome {
        let toolbox = AskToolbox(ledger: ledger, format: format, progress: progress)
        let reply: String
        do {
            reply = try await model.respond(
                to: question, instructions: instructions(ledger, format: format), toolbox: toolbox)
        } catch {
            // A refusal, a guardrail or a question too long for the model: the questions to try.
            return .cannotAnswer
        }
        guard let answer = toolbox.answers.last else { return .cannotAnswer }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains(cannotAnswerReply) { return .cannotAnswer }
        let allowed = toolbox.transcript.joined(separator: "\n") + "\n" + question
        let sentence =
            isUsable(trimmed, allowed: allowed) ? trimmed : AskText(ledger: ledger, format: format).sentence(answer)
        return .answer(answer, sentence: sentence)
    }

    /// A suggested question or follow-up: its query, Penny's sentence, no model.
    public static func answer(_ suggestion: AskSuggestion, ledger: AskLedger, format: AskFormat) -> AskOutcome {
        let answer = ledger.answer(suggestion.query)
        return .answer(answer, sentence: AskText(ledger: ledger, format: format).sentence(answer))
    }

    /// Whether the model's sentence can be shown: one short paragraph, and every number in it
    /// (amounts, percentages, dates, counts) is one Penny gave it or the question had.
    public static func isUsable(_ sentence: String, allowed: String) -> Bool {
        guard !sentence.isEmpty, sentence.count <= 400, !sentence.contains("\n") else { return false }
        let known = Set(numbers(in: allowed))
        return numbers(in: sentence).allSatisfy(known.contains)
    }

    /// The numbers in `text`: each run of digits with the separators inside it ("1,883.35",
    /// "1 450,00"), without separators at either end.
    static func numbers(in text: String) -> [String] {
        let separators: Set<Character> = [",", ".", " ", "\u{00A0}", "\u{202F}", "'", "’"]
        var result: [String] = []
        var current = ""
        for character in text {
            if character.isASCII, character.isNumber {
                current.append(character)
            } else if !current.isEmpty, separators.contains(character) {
                current.append(character)
            } else if !current.isEmpty {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result.map { String($0.reversed().drop { separators.contains($0) }.reversed()) }
    }

    /// The model's instructions: what it may do, today, and the names it can use.
    public static func instructions(_ ledger: AskLedger, format: AskFormat) -> String {
        let today = format.today
        let expense = ledger.report.categories.filter { $0.kind == .expense }.prefix(40).map(\.name)
        let other = ledger.report.categories.filter { $0.kind != .expense }.prefix(15).map(\.name)
        let trips = ledger.report.ledger.trips.prefix(15).map(\.name)
        let accounts = ledger.report.ledger.accounts.prefix(15).map(\.name)
        let households = ledger.households.prefix(10).map(\.name)
        func list(_ names: [String]) -> String { names.isEmpty ? "none" : names.joined(separator: ", ") }
        return """
            You answer one question about the person's own money in Penny, an expense tracker. \
            Call one of the tools to get Penny's numbers, then answer in one short, friendly sentence. \
            Never calculate, estimate or invent an amount, a date or a count: use only what the tool returned, \
            written exactly as the tool wrote it. If the tool says a name doesn't exist, call it again with a \
            name from its list. If no tool can answer (a prediction, a budget, advice, or anything that isn't \
            about recorded entries), don't call a tool and reply only \(cannotAnswerReply).
            Today is \(format.month(MonthKey(today))) \(today.day), \(today.year). Amounts are the person's \
            share, in \(format.currency).
            Expense categories: \(list(Array(expense))). Other categories: \(list(Array(other))).
            Trips: \(list(Array(trips))). Accounts: \(list(Array(accounts))). Households: \(list(Array(households))).
            """
    }
}
