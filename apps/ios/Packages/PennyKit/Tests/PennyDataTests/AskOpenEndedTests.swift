import Foundation
import PennyData
import PennyDomain
import Synchronization
import Testing

/// A stand-in for the on-device model on open-ended questions: chains the given tool calls, then
/// streams its reply in pieces. A second call (Penny's rewrite request) gets `rewrite`.
final class StubOpenModel: AskLanguageModel, Sendable {
    let probes: [AskProbe]
    let calls: [AskRequest]
    let reply: String
    let rewrite: String
    let error: (any Error)?
    let prompts = Mutex<[String]>([])
    let instructions = Mutex<[String]>([])

    init(
        probes: [AskProbe] = [], calls: [AskRequest] = [], reply: String, rewrite: String = "",
        error: (any Error)? = nil
    ) {
        self.probes = probes
        self.calls = calls
        self.reply = reply
        self.rewrite = rewrite
        self.error = error
    }

    func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
        prompts.withLock { $0.append(question) }
        return rewrite
    }

    func stream(to question: String, instructions: String, toolbox: AskToolbox)
        -> AsyncThrowingStream<String, any Error>
    {
        prompts.withLock { $0.append(question) }
        self.instructions.withLock { $0.append(instructions) }
        let reply = reply
        let error = error
        let probes = probes
        let calls = calls
        return AsyncThrowingStream { continuation in
            for probe in probes { _ = toolbox.probe(probe) }
            for call in calls { _ = toolbox.run(call) }
            if let error {
                continuation.finish(throwing: error)
                return
            }
            // Word by word, as the model writes.
            var text = ""
            for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                text += (text.isEmpty ? "" : " ") + word
                continuation.yield(text)
            }
            continuation.finish()
        }
    }
}

/// Open-ended questions (MAZ-298): the model chains Penny's tools, its answer streams in sentence
/// by sentence once checked, a figure no tool gave is rewritten away or dropped, Based on lists the
/// figures used, and advice is refused.
struct AskOpenEndedTests {
    let ledger = AskOpenSample.askLedger
    let format = AskOpenSample.format

    static let why =
        "You've spent $1,883.35 so far in November, $150.65 more than by this point in October (+9%).\n\n"
        + "Most of it is Transport, $156.00 against $54.00, and Groceries, $158.77 against $96.30. Rent didn't change."

    func investigate(_ question: String, _ model: StubOpenModel) async -> (AskOutcome, [AskEvent]) {
        let events = Mutex<[AskEvent]>([])
        let outcome = await AskService.investigate(
            question, ledger: ledger, format: format, model: model,
            events: { event in events.withLock { $0.append(event) } })
        return (outcome, events.withLock { $0 })
    }

    // MARK: Tool chaining and Based on

    @Test("whenTheModelChainsTools_Investigate_ShouldShowTheCheckedAnswerWithItsFiguresInOrder")
    func chaining() async throws {
        let model = StubOpenModel(
            probes: [
                .sameDays(period: .thisMonth), .sameDays(period: .thisMonth, category: "Transport"),
                .sameDays(period: .thisMonth, category: "Groceries"),
            ],
            reply: Self.why)
        let (outcome, events) = await investigate("Why did I spend more this month?", model)
        guard case .reasoned(let reasoned) = outcome else {
            Issue.record("expected a reasoned answer, got \(outcome)")
            return
        }
        #expect(reasoned.sentences.count == 3)
        #expect(reasoned.sentences.map(\.startsParagraph) == [true, true, false])
        #expect(reasoned.checked == 7)
        #expect(reasoned.leftOut == 0)
        #expect(reasoned.text == Self.why)
        #expect(
            reasoned.figures.map(\.title) == [
                "Spending · Nov 1–9", "Spending · Oct 1–9", "Transport · Nov 1–9", "Groceries · Nov 1–9",
            ])
        #expect(reasoned.figures.map(\.amount) == [1_883_35, 1_732_70, 156_00, 158_77])
        #expect(reasoned.figures[2].filters?.categoryId == "transport")
        #expect(reasoned.figures[1].filters?.through == AskSample.date("2026-10-09"))
        #expect(reasoned.subjects.contains("Transport"))
        #expect(reasoned.subjects.contains("Groceries"))
        #expect(reasoned.sentences[0].figures == ["$1,883.35", "$150.65", "+9%"])
        // The steps came first, in Penny's words; then the sentences, one after another.
        let steps = events.compactMap { if case .step(let step) = $0 { step } else { nil } }
        #expect(steps.map(\.doing) == ["Comparing November with October", "Checking Transport", "Checking Groceries"])
        let streamed = events.compactMap { if case .sentences(let sentences) = $0 { sentences.count } else { nil } }
        #expect(streamed == [1, 2, 3])
        #expect(
            reasoned.followUps.map(\.title) == ["Where could I cut back?", "Transport this month"])
        // The model got the compact summary and the open-ended rules up front.
        let instructions = try #require(model.instructions.withLock { $0.first })
        #expect(instructions.contains("Spending Nov 1–9: $1,883.35"))
        #expect(instructions.contains(AskService.outOfScopeReply))
        #expect(instructions.contains("Today is Monday, November 9, 2026"))
    }

    @Test("whenTheModelAnswersFromTheSummary_Investigate_ShouldStillCheckEveryFigure")
    func summaryOnly() async {
        let model = StubOpenModel(reply: "Repeating charges add up to $151.99 a month.")
        guard case .reasoned(let reasoned) = await investigate("What repeats?", model).0 else {
            Issue.record("expected a reasoned answer")
            return
        }
        #expect(reasoned.checked == 1)
        #expect(reasoned.figures.map(\.title) == ["Repeating charges"])
        #expect(reasoned.figures.first?.destination == .recurring)
    }

    // MARK: The guardrail

    @Test("whenAFigureIsMadeUp_Investigate_ShouldAskForARewriteAndShowItWithTheNote")
    func rewritten() async {
        let model = StubOpenModel(
            probes: [.unusual(.thisWeek)],
            reply:
                "One entry stands out: Taxi Coop on Wednesday, $94.00, far above your usual ride there, $21.40. "
                + "That's $72.60 more, 4.4 times usual. Everything else this week is close to what you usually spend.",
            rewrite: "That's far more than usual.")
        let (outcome, events) = await investigate("Anything unusual this week?", model)
        guard case .reasoned(let reasoned) = outcome else {
            Issue.record("expected a reasoned answer")
            return
        }
        #expect(reasoned.leftOut == 2)
        #expect(reasoned.checked == 2)
        #expect(
            reasoned.sentences.map(\.text) == [
                "One entry stands out: Taxi Coop on Wednesday, $94.00, far above your usual ride there, $21.40.",
                "That's far more than usual.",
                "Everything else this week is close to what you usually spend.",
            ])
        #expect(reasoned.figures.map(\.title) == ["Taxi Coop · Nov 4", "Taxi Coop · usual"])
        #expect(reasoned.followUps.map(\.title) == ["Taxi Coop this year", "Transport this month"])
        // Penny asked once, naming the figures it couldn't confirm.
        let prompts = model.prompts.withLock { $0 }
        #expect(prompts.count == 2)
        #expect(prompts[1].contains("(leave out: $72.60, 4.4)"))
        // The unconfirmed sentence never streamed.
        for case .sentences(let sentences) in events {
            #expect(!sentences.contains { $0.text.contains("4.4") })
        }
    }

    @Test("whenTheRewriteStillDoesntCheck_Investigate_ShouldDropTheSentence")
    func dropped() async {
        let model = StubOpenModel(
            probes: [.unusual(.thisWeek)],
            reply: "Taxi Coop cost $94.00 on Wednesday. That's 4.4 times usual.",
            rewrite: "That's 4.39 times usual.")
        guard case .reasoned(let reasoned) = await investigate("Anything unusual this week?", model).0 else {
            Issue.record("expected a reasoned answer")
            return
        }
        #expect(reasoned.sentences.map(\.text) == ["Taxi Coop cost $94.00 on Wednesday."])
        #expect(reasoned.leftOut == 1)
        #expect(reasoned.checked == 1)
    }

    @Test("whenNothingChecks_Investigate_ShouldSayItCouldntAnswer")
    func nothingChecks() async {
        let model = StubOpenModel(
            probes: [.repeating], reply: "You could save $500.00 a year.", rewrite: "You could save $499.00.")
        #expect(await investigate("Where could I cut back?", model).0 == .cannotAnswer)
    }

    // MARK: Out of scope

    @Test("whenTheQuestionAsksForInvestingAdvice_Investigate_ShouldRefuseWithoutTheModel")
    func advice() async {
        let model = StubOpenModel(reply: "Yes, buy ETFs.")
        #expect(await investigate("Should I move my savings into ETFs?", model).0 == .outOfScope)
        #expect(model.prompts.withLock { $0 }.isEmpty)
        #expect(AskService.isAdvice("Should I buy bitcoin?"))
        #expect(AskService.isAdvice("Is it a good idea to pay off my loan?"))
        #expect(!AskService.isAdvice("How much did I invest this year?"))
        #expect(!AskService.isAdvice("Where could I cut back?"))
        #expect(!AskService.isAdvice("How much did I spend on shares in Apartment?"))
        #expect(AskText.outOfScopeWords("Should I move my savings into ETFs?") == "ETF")
        #expect(AskText.outOfScopeWords("Should I pay my mortgage early?") == "mortgage")
    }

    @Test("whenTheModelRefuses_Investigate_ShouldShowTheRefusal")
    func modelRefuses() async {
        let model = StubOpenModel(reply: AskService.outOfScopeReply)
        #expect(await investigate("What will the market do?", model).0 == .outOfScope)
        let cannot = StubOpenModel(reply: AskService.cannotAnswerReply)
        #expect(await investigate("Tell me a joke", cannot).0 == .cannotAnswer)
    }

    @Test("whenTheModelFails_Investigate_ShouldSayItCouldntAnswer")
    func failure() async {
        let model = StubOpenModel(probes: [.repeating], reply: "", error: StubFailure())
        #expect(await investigate("Where could I cut back?", model).0 == .cannotAnswer)
    }

    // MARK: Simple questions keep their answer card

    @Test("whenOneQueryAnswersInOneSentence_Investigate_ShouldShowItsAnswerCard")
    func structured() async {
        let model = StubOpenModel(
            calls: [AskRequest(.total, period: .thisMonth, category: "food")],
            reply: "You've spent $80.60 on Food & drinks this month.")
        guard case .answer(let answer, let sentence) = await investigate("Food this month?", model).0 else {
            Issue.record("expected an answer card")
            return
        }
        #expect(answer.total == 80_60)
        #expect(sentence == "You've spent $80.60 on Food & drinks this month.")
    }

    // MARK: Cancelling

    @Test("whenStopped_Investigate_ShouldEndWithoutAnAnswer")
    func stopped() async {
        let model = StubOpenModel(probes: [.repeating], reply: "Repeating charges add up to $151.99 a month.")
        let task = Task { await AskService.investigate("What repeats?", ledger: ledger, format: format, model: model) }
        task.cancel()
        #expect(await task.value == .cannotAnswer)
    }

    // MARK: Suggestions

    @Test("whenTheModelIsAvailable_OpenSuggestions_ShouldBeTheCardsQuestions")
    func suggestions() {
        let questions = AskOpenQuestion.suggested(ledger, format: format)
        #expect(
            questions.map(\.title) == [
                "Why did I spend more this month?", "Where could I cut back?", "Anything unusual this week?",
                "How does Montréal weekend compare with my other trips?",
            ])
        // One trip: nothing to compare it with.
        #expect(AskOpenQuestion.suggested(AskSample.askLedger, format: format).count == 3)
    }

    // MARK: Siri's Open in Penny

    @Test("whenSiriAnswered_AskLink_ShouldCarryTheQuestionAndFiguresTheirDays")
    func links() throws {
        let url = try #require(DeepLink.askURL(question: "Why did I spend more this month?"))
        #expect(DeepLink(url: url) == .askQuestion("Why did I spend more this month?"))
        #expect(DeepLink(url: try #require(URL(string: "penny:///transactions?ask=1&question=%20"))) == .ask)
        let filters = ActivityFilters(
            period: .month(MonthKey(year: 2026, month: 10)!), kind: .expense, through: AskSample.date("2026-10-09"))
        let link = try #require(DeepLink.activityURL(filters))
        #expect(DeepLink(url: link) == .activityFilters(filters))
    }

    // MARK: Reading sentences

    @Test("whenTextStreams_SentenceReader_ShouldWaitForEachWholeSentence")
    func reader() async {
        let model = StubOpenModel(
            reply: "Nov 1–9 vs. Oct 1–9: up $150.65. That's 9% (+9%). It costs $151.99 a month.\nDone")
        let events = await investigate("What repeats?", model).1
        let last = events.compactMap { if case .sentences(let sentences) = $0 { sentences } else { nil } }.last
        #expect(
            last?.map(\.text) == [
                "Nov 1–9 vs. Oct 1–9: up $150.65.", "That's 9% (+9%).", "It costs $151.99 a month.", "Done",
            ])
        #expect(last?.last?.startsParagraph == true)
    }
}
