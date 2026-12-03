import Foundation
public import PennyDomain

/// One sentence of a reasoned answer, shown only once its figures are confirmed.
public struct AskSentence: Hashable, Sendable, Identifiable {
    /// Its place in the model's text, so a rewritten sentence goes back where it was.
    public let id: Int
    public let text: String
    /// The confirmed figures as written, drawn in bold.
    public let figures: [String]
    /// It begins a paragraph.
    public let startsParagraph: Bool

    public init(id: Int, text: String, figures: [String], startsParagraph: Bool) {
        self.id = id
        self.text = text
        self.figures = figures
        self.startsParagraph = startsParagraph
    }
}

/// An open-ended question Penny suggests (`iphone-ask-open-suggestions`): answered by the model.
public struct AskOpenQuestion: Hashable, Sendable, Identifiable {
    public enum Symbol: Hashable, Sendable {
        case trend, cutBack, unusual, trips
    }

    /// `why`, `cutBack`, `unusual`, `trips`.
    public let id: String
    public let title: String
    public let symbol: Symbol

    public init(id: String, title: String, symbol: Symbol) {
        self.id = id
        self.title = title
        self.symbol = symbol
    }

    public static let cutBack = AskOpenQuestion(id: "cutBack", title: "Where could I cut back?", symbol: .cutBack)

    /// "Ask anything", in the cards' order: why this month is up (or down), where to cut back,
    /// anything unusual this week, and the newest trip against the others when there are two.
    public static func suggested(_ ledger: AskLedger, format: AskFormat) -> [AskOpenQuestion] {
        let month = MonthKey(ledger.today)
        let less =
            month.shifted(by: -1).flatMap { ledger.sameDays(AskScope(period: .month(month)), with: .month($0)) }
            .map { $0.total < $0.previousTotal } ?? false
        var result = [
            AskOpenQuestion(id: "why", title: "Why did I spend \(less ? "less" : "more") this month?", symbol: .trend),
            cutBack,
            AskOpenQuestion(id: "unusual", title: "Anything unusual this week?", symbol: .unusual),
        ]
        if ledger.report.ledger.trips.count >= 2, let trip = ledger.latestTrip {
            result.append(
                AskOpenQuestion(
                    id: "trips", title: "How does \(trip.name) compare with my other trips?", symbol: .trips))
        }
        return result
    }
}

/// A chip under an answer: a quick answer from Penny's queries, or an open-ended question.
public enum AskFollowUp: Hashable, Sendable, Identifiable {
    case quick(AskSuggestion)
    case open(AskOpenQuestion)

    public var id: String {
        switch self {
        case .quick(let suggestion): suggestion.id
        case .open(let question): "open.\(question.id)"
        }
    }

    public var title: String {
        switch self {
        case .quick(let suggestion): suggestion.title
        case .open(let question): question.title
        }
    }
}

/// A reasoned answer to an open-ended question (`iphone-ask-reasoned`, `iphone-ask-long`,
/// `iphone-ask-unchecked`).
public struct AskReasoned: Hashable, Sendable {
    public let sentences: [AskSentence]
    /// **Based on**: every figure the text uses, in the order first mentioned, repeats merged.
    public let figures: [AskFigure]
    /// "All 7 figures checked against your entries".
    public let checked: Int
    /// "I couldn't confirm one figure, so I left it out."
    public let leftOut: Int
    /// The categories, merchants and trips the text names, drawn in semibold.
    public let subjects: [String]
    public let followUps: [AskFollowUp]

    public init(
        sentences: [AskSentence], figures: [AskFigure], checked: Int, leftOut: Int, subjects: [String] = [],
        followUps: [AskFollowUp] = []
    ) {
        self.sentences = sentences
        self.figures = figures
        self.checked = checked
        self.leftOut = leftOut
        self.subjects = subjects
        self.followUps = followUps
    }

    /// The whole text, paragraphs separated by a blank line.
    public var text: String {
        sentences.enumerated().map { index, sentence in
            (index > 0 ? (sentence.startsParagraph ? "\n\n" : " ") : "") + sentence.text
        }.joined()
    }
}

/// What Penny tells Ask while it looks into a question.
public enum AskEvent: Hashable, Sendable {
    /// A tool was called: a new "Looking into it" line.
    case step(AskStep)
    /// The confirmed sentences so far, in order (the answer streaming in).
    case sentences([AskSentence])
}

/// Reads the model's text as it streams and hands out whole sentences.
struct AskSentenceReader {
    private var consumed = 0
    private var nextStartsParagraph = true
    private var slot = 0

    static let abbreviations: Set<String> = ["vs", "e.g", "i.e", "approx", "etc", "mr", "mrs", "dr", "st"]

    /// The sentences `snapshot` (the whole text so far) completes. A sentence ends at ".", "!",
    /// "?" or "…" followed by a space and something that isn't a lowercase letter or a digit, or
    /// at a line break.
    mutating func feed(_ snapshot: String) -> [(id: Int, text: String, startsParagraph: Bool)] {
        let characters = Array(snapshot)
        guard consumed <= characters.count else { return [] }
        var result: [(Int, String, Bool)] = []
        var index = consumed
        while index < characters.count {
            let character = characters[index]
            var end: Int?
            var paragraph = false
            if character == "\n" {
                end = index
                paragraph = true
            } else if ".!?…".contains(character) {
                // Closing quotes and brackets stay with their sentence.
                var next = index + 1
                while next < characters.count, "\"”’)".contains(characters[next]) { next += 1 }
                var after = next
                while after < characters.count, characters[after] == " " || characters[after] == "\u{00A0}" {
                    after += 1
                }
                // Without what follows yet, wait for more text (or `finish`).
                if after < characters.count, after > next || characters[after] == "\n" {
                    let following = characters[after]
                    let word =
                        String(characters[consumed..<index]).split { !$0.isLetter && $0 != "." }.last
                        .map { $0.lowercased() } ?? ""
                    if following == "\n"
                        || (!(following.isLowercase || following.isNumber) && !Self.abbreviations.contains(word))
                    {
                        end = next
                        paragraph = following == "\n"
                    }
                }
            }
            if let end {
                let text = String(characters[consumed..<min(end, characters.count)])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    result.append((slot, text, nextStartsParagraph))
                    slot += 1
                    nextStartsParagraph = false
                }
                if paragraph { nextStartsParagraph = true }
                consumed = end
                // Line breaks after the sentence start a paragraph.
                while consumed < characters.count, characters[consumed].isWhitespace {
                    if characters[consumed] == "\n" { nextStartsParagraph = true }
                    consumed += 1
                }
                index = consumed
            } else {
                index += 1
            }
        }
        return result
    }

    /// The last sentence, once the text is complete.
    mutating func finish(_ snapshot: String) -> [(id: Int, text: String, startsParagraph: Bool)] {
        var result = feed(snapshot)
        let characters = Array(snapshot)
        if consumed < characters.count {
            let text = String(characters[consumed...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                result.append((slot, text, nextStartsParagraph))
                slot += 1
            }
            consumed = characters.count
        }
        return result
    }
}

extension AskService {
    /// The model's reply to advice or anything outside the person's entries.
    public static let outOfScopeReply = "OUT_OF_SCOPE"

    /// Asks a typed or open-ended question (MAZ-298): the model looks into it with Penny's tools,
    /// chaining as many calls as it needs, and writes a reasoned answer that streams in sentence
    /// by sentence. **Guardrail:** each sentence is checked (`AskGuardrail`) before it's shown; a
    /// sentence with a figure no tool gave is rewritten by the model without it once, and dropped
    /// if it still doesn't check. A question answered by one of Penny's queries in one sentence
    /// gets that query's answer card.
    public static func investigate(
        _ question: String, ledger: AskLedger, format: AskFormat, model: any AskLanguageModel,
        progress: @escaping @Sendable (AskQuery) -> Void = { _ in },
        events: @escaping @Sendable (AskEvent) -> Void = { _ in }
    ) async -> AskOutcome {
        if isAdvice(question) { return .outOfScope }
        let toolbox = AskToolbox(ledger: ledger, format: format, progress: progress) { events(.step($0)) }
        let summary = toolbox.summary()
        var reader = AskSentenceReader()
        var accepted: [(sentence: AskSentence, figureIDs: [String])] = []
        var held: [(id: Int, text: String, startsParagraph: Bool, unconfirmed: [String])] = []
        var refused = false
        var cannot = false
        func take(_ pieces: [(id: Int, text: String, startsParagraph: Bool)]) {
            var changed = false
            for piece in pieces {
                if piece.text.contains(outOfScopeReply) {
                    refused = true
                    continue
                }
                if piece.text.contains(cannotAnswerReply) {
                    cannot = true
                    continue
                }
                let guardrail = AskGuardrail(
                    evidence: toolbox.evidence, currency: format.currency, locale: format.locale,
                    subjects: AskService.subjects(toolbox))
                let result = guardrail.check(piece.text)
                if result.isConfirmed {
                    accepted.append(
                        (
                            AskSentence(
                                id: piece.id, text: piece.text, figures: result.confirmed,
                                startsParagraph: piece.startsParagraph), result.figureIDs
                        ))
                    changed = true
                } else {
                    held.append((piece.id, piece.text, piece.startsParagraph, result.unconfirmed))
                }
            }
            if changed { events(.sentences(accepted.map(\.sentence).sorted { $0.id < $1.id })) }
        }
        var last = ""
        do {
            for try await snapshot in model.stream(
                to: question, instructions: openInstructions(ledger, format: format, summary: summary),
                toolbox: toolbox)
            {
                try Task.checkCancellation()
                last = snapshot
                take(reader.feed(snapshot))
            }
            take(reader.finish(last))
        } catch {
            // Stopped, a refusal, a guardrail of the model's own or a question too long for it.
            return .cannotAnswer
        }
        if Task.isCancelled { return .cannotAnswer }
        let leftOut = held.reduce(0) { $0 + $1.unconfirmed.count }
        // Ask the model once to say the held sentences without the figures Penny couldn't confirm.
        if !held.isEmpty {
            let prompt = rewritePrompt(held.map { ($0.text, $0.unconfirmed) })
            let reply = try? await model.respond(
                to: prompt, instructions: rewriteInstructions, toolbox: AskToolbox(ledger: ledger, format: format))
            if Task.isCancelled { return .cannotAnswer }
            let lines = (reply ?? "").split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .map { $0.drop { $0.isNumber || $0 == "." || $0 == ")" || $0 == " " } }
                .map(String.init).filter { !$0.isEmpty }
            let guardrail = AskGuardrail(
                evidence: toolbox.evidence, currency: format.currency, locale: format.locale,
                subjects: AskService.subjects(toolbox))
            for (index, line) in lines.prefix(held.count).enumerated() {
                let result = guardrail.check(line)
                guard result.isConfirmed, !line.contains(outOfScopeReply), !line.contains(cannotAnswerReply)
                else { continue }
                let slot = held[index]
                accepted.append(
                    (
                        AskSentence(
                            id: slot.id, text: line, figures: result.confirmed, startsParagraph: slot.startsParagraph),
                        result.figureIDs
                    ))
            }
            accepted.sort { $0.sentence.id < $1.sentence.id }
            if !accepted.isEmpty { events(.sentences(accepted.map(\.sentence))) }
        }
        let sentences = accepted.map(\.sentence).sorted { $0.id < $1.id }
        let answers = toolbox.answers
        // One of Penny's queries, said in a sentence: its answer card, as for a suggested question.
        if toolbox.probes.isEmpty, answers.count == 1, let answer = answers.first {
            if sentences.count == 1, leftOut == 0 { return .answer(answer, sentence: sentences[0].text) }
            if sentences.count <= 1, !refused, !cannot {
                return .answer(answer, sentence: AskText(ledger: ledger, format: format).sentence(answer))
            }
        }
        if sentences.isEmpty { return refused ? .outOfScope : .cannotAnswer }
        let all = toolbox.figures
        var used: [AskFigure] = []
        for id in accepted.sorted(by: { $0.sentence.id < $1.sentence.id }).flatMap(\.figureIDs) {
            guard !used.contains(where: { $0.id == id }), let figure = all.first(where: { $0.id == id }) else {
                continue
            }
            used.append(figure)
            // A comparison shows both sides.
            if let related = figure.related, !used.contains(where: { $0.id == related }),
                let other = all.first(where: { $0.id == related })
            {
                used.append(other)
            }
        }
        let text = sentences.map(\.text).joined(separator: " ")
        var subjects: [String] = []
        for name in all.compactMap(\.subject) + ledger.report.categories.map(\.name)
        where !subjects.contains(name) && text.range(of: name, options: [.caseInsensitive]) != nil {
            subjects.append(name)
        }
        let reasoned = AskReasoned(
            sentences: sentences, figures: Array(used.prefix(8)),
            checked: sentences.reduce(0) { $0 + $1.figures.count },
            leftOut: leftOut, subjects: subjects,
            followUps: followUps(question: question, figures: used, ledger: ledger, format: format))
        return .reasoned(reasoned)
    }

    /// What each figure the tools made is about, for the guardrail.
    static func subjects(_ toolbox: AskToolbox) -> [String: String] {
        var result: [String: String] = [:]
        for figure in toolbox.figures { if let subject = figure.subject { result[figure.id] = subject } }
        return result
    }

    /// Advice and investing questions Penny refuses without asking the model (the model refuses
    /// the rest with `outOfScopeReply`).
    public static func isAdvice(_ question: String) -> Bool {
        let text = " " + SearchText.normalize(question) + " "
        let products = [" etf", " etfs ", " stock", " crypto", " bitcoin", " index fund", " mutual fund"]
        if products.contains(where: text.contains) { return true }
        let asks = [" should i ", " should we ", " is it a good idea ", " recommend", " advice", " advise"]
        let money = [" invest", " buy ", " sell ", " savings", " mortgage", " retire", " loan", " debt", " tax"]
        return asks.contains(where: text.contains) && money.contains(where: text.contains)
    }

    static func rewritePrompt(_ sentences: [(text: String, unconfirmed: [String])]) -> String {
        let lines = sentences.enumerated().map { index, item in
            "\(index + 1). \(item.text) (leave out: \(item.unconfirmed.joined(separator: ", ")))"
        }
        return "Rewrite each sentence without the figures in brackets, which Penny couldn't confirm. "
            + "Keep every other figure exactly as written. Reply with the sentences only, one per line, in order.\n"
            + lines.joined(separator: "\n")
    }

    static let rewriteInstructions =
        "You edit sentences about the person's spending. Remove the figures you're told to leave out, "
        + "and add no figure, amount, percentage or date of your own."

    /// The open-ended instructions: what the model may do, today, the compact summary and the
    /// names it can use.
    public static func openInstructions(_ ledger: AskLedger, format: AskFormat, summary: String) -> String {
        let today = format.today
        let expense = ledger.report.categories.filter { $0.kind == .expense }.prefix(30).map(\.name)
        let trips = ledger.report.ledger.trips.prefix(10).map(\.name)
        let accounts = ledger.report.ledger.accounts.prefix(10).map(\.name)
        func list(_ names: [String]) -> String { names.isEmpty ? "none" : names.joined(separator: ", ") }
        return """
            You answer questions about the person's own spending in Penny, an expense tracker, on their device. \
            Look into the question with the tools, calling as many as you need one after another. Then answer in \
            two to five short, friendly sentences that explain what you found. Every amount, percentage and count \
            you write must be copied exactly from a tool result or the summary below: never calculate, estimate, \
            round or invent one. If the question asks for investing, financial or tax advice, a prediction, or \
            anything that isn't about the person's recorded entries, call no tool and reply only \(outOfScopeReply). \
            If the tools can't answer it, reply only \(cannotAnswerReply).
            Today is \(format.weekday(today)), \(format.month(MonthKey(today))) \(today.day), \(today.year). \
            Amounts are the person's share, in \(format.currency).
            \(summary)
            Expense categories: \(list(Array(expense))). Trips: \(list(Array(trips))). Accounts: \(list(Array(accounts))).
            """
    }

    /// The chips under a reasoned answer: a merchant's year and its category's month for an
    /// entry, or another open question and the first category's month.
    static func followUps(question: String, figures: [AskFigure], ledger: AskLedger, format: AskFormat)
        -> [AskFollowUp]
    {
        let month = MonthKey(ledger.today)
        var result: [AskFollowUp] = []
        func categoryMonth(_ id: String) -> AskFollowUp? {
            guard let category = ledger.report.categories.first(where: { $0.id == id }) else { return nil }
            return .quick(
                AskSuggestion(
                    id: "categoryMonth", title: "\(category.name) this month", symbol: .category(icon: category.icon),
                    query: .total(AskScope(period: .month(month), kind: category.kind, categoryId: category.id))))
        }
        if let entry = figures.first(where: { $0.id.hasPrefix("entry:") }), let filters = entry.filters,
            let merchant = filters.merchant
        {
            result.append(
                .quick(
                    AskSuggestion(
                        id: "merchantYear", title: "\(merchant) this year", symbol: .search,
                        query: .total(AskScope(period: .year(ledger.today.year), merchant: merchant)))))
            let id = ledger.report.recorded.first { "entry:\($0.id)" == entry.id }?.categoryId
            if let id, let chip = categoryMonth(id) { result.append(chip) }
            return result
        }
        let asked = SearchText.normalize(question)
        if let open = AskOpenQuestion.suggested(ledger, format: format)
            .first(where: { SearchText.normalize($0.title) != asked && $0.id != "trips" })
        {
            result.append(.open(open))
        }
        if let id = figures.compactMap({ $0.filters?.categoryId }).first, let chip = categoryMonth(id) {
            result.append(chip)
        }
        return result
    }
}
