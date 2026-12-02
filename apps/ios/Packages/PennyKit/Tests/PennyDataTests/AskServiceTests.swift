import Foundation
import PennyData
import PennyDomain
import Synchronization
import Testing

/// A stand-in for the on-device model: makes the given tool calls, then replies. Tests never use
/// the system model, and its wording is never snapshot-tested.
struct StubAskModel: AskLanguageModel {
    var calls: [AskRequest] = []
    var reply: @Sendable ([String]) -> String = { _ in "Here you go." }
    var error: (any Error)?

    func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
        if let error { throw error }
        let outputs = calls.map(toolbox.run)
        return reply(outputs)
    }
}

struct StubFailure: Error {}

/// Ask Penny's service (MAZ-298): the model's tool calls choose Penny's queries, the answer's
/// numbers are Penny's, and the model's sentence is shown only when every number in it is one
/// Penny gave it. Suggested questions skip the model.
struct AskServiceTests {
    let ledger = AskSample.askLedger
    let format = AskSample.format

    func ask(_ question: String, _ model: StubAskModel) async -> AskOutcome {
        await AskService.ask(question, ledger: ledger, format: format, model: model)
    }

    @Test("whenTheModelCallsTotal_Ask_ShouldShowPennysAnswerWithTheModelsSentence")
    func modelSentence() async {
        let model = StubAskModel(
            calls: [AskRequest(.total, period: .thisMonth, category: "food")],
            reply: { _ in "You've spent $80.60 on Food & drinks this month." })
        guard case .answer(let answer, let sentence) = await ask("How much on food this month?", model) else {
            Issue.record("expected an answer")
            return
        }
        #expect(answer.total == 80_60)
        #expect(answer.scope.categoryId == "food")
        #expect(sentence == "You've spent $80.60 on Food & drinks this month.")
    }

    @Test("whenTheModelChoosesAQuery_Progress_ShouldBeToldBeforeTheAnswer")
    func progress() async {
        let model = StubAskModel(calls: [AskRequest(.total, period: .lastMonth)])
        let seen = Mutex<[AskQuery]>([])
        _ = await AskService.ask("Last month?", ledger: ledger, format: format, model: model) { query in
            seen.withLock { $0.append(query) }
        }
        #expect(seen.withLock { $0 } == [.total(AskScope(period: .month(MonthKey(year: 2026, month: 10)!)))])
        #expect(AskSample.text.working(seen.withLock { $0 }.first) == "Adding up October…")
        #expect(AskSample.text.working(nil) == "Adding up your entries…")
    }

    @Test("whenTheModelSaysAnAmountPennyDidntGiveIt_Ask_ShouldUsePennysOwnSentence")
    func inventedAmount() async {
        let model = StubAskModel(
            calls: [AskRequest(.total, period: .thisMonth)],
            reply: { _ in "You've spent about $1,900.00 this month." })
        guard case .answer(let answer, let sentence) = await ask("What did I spend this month?", model) else {
            Issue.record("expected an answer")
            return
        }
        #expect(answer.total == 1_883_35)
        #expect(sentence == AskSample.text.sentence(answer))
        #expect(sentence.contains("$1,883.35"))
    }

    @Test("whenTheModelCallsNoTool_Ask_ShouldSayItCouldntAnswer")
    func noTool() async {
        let model = StubAskModel(reply: { _ in AskService.cannotAnswerReply })
        #expect(await ask("Will I go over budget next month?", model) == .cannotAnswer)
    }

    @Test("whenTheModelFails_Ask_ShouldSayItCouldntAnswer")
    func failure() async {
        let model = StubAskModel(calls: [AskRequest(.total, period: .thisMonth)], error: StubFailure())
        #expect(await ask("This month?", model) == .cannotAnswer)
    }

    @Test("whenANameIsUnknown_Toolbox_ShouldListTheKnownNamesAndComputeNothing")
    func unknownName() {
        let toolbox = AskToolbox(ledger: ledger, format: format)
        let output = toolbox.run(AskRequest(.total, period: .thisMonth, category: "Pets"))
        #expect(output.contains("“Food & drinks”"))
        #expect(toolbox.answers.isEmpty)
        let trip = toolbox.run(AskRequest(.total, period: .thisMonth, trip: "Lisbon"))
        #expect(trip.contains("“Montréal weekend”"))
        let month = toolbox.run(AskRequest(.total, period: .month))
        #expect(month.contains("month"))
        #expect(toolbox.answers.isEmpty)
        #expect(toolbox.requests.count == 3)
    }

    @Test("whenTheModelRetriesWithAKnownName_Ask_ShouldShowTheLastAnswer")
    func retry() async {
        let model = StubAskModel(
            calls: [
                AskRequest(.total, period: .allTime, trip: "Montreal trip"),
                AskRequest(.total, period: .allTime, trip: "Montréal"),
            ],
            reply: { _ in "You spent $186.40 on Montréal weekend." })
        guard case .answer(let answer, _) = await ask("Trip total for Montreal", model) else {
            Issue.record("expected an answer")
            return
        }
        #expect(answer.total == 186_40)
        #expect(answer.entries.count == 4)
    }

    @Test("whenEveryToolIsCalled_Toolbox_ShouldGiveTheModelPennysFormattedNumbers")
    func outputs() {
        let toolbox = AskToolbox(ledger: ledger, format: format)
        let total = toolbox.run(AskRequest(.total, period: .thisMonth))
        #expect(total.contains("Total: $1,883.35 (Your share · Nov 1–9 · 6 categories)"))
        #expect(total.contains("Home $1,450.00 (77%)"))
        let top = toolbox.run(AskRequest(.top, period: .thisYear, dimension: .entry, limit: 1))
        #expect(top.contains("Laptop $1,899.00 on Mar 14"))
        let compare = toolbox.run(AskRequest(.compare, period: .thisMonth))
        #expect(compare.contains("October $1,756.40"))
        let list = toolbox.run(AskRequest(.list, period: .allTime, merchant: "Metro"))
        #expect(list.contains("Metro $109.87 on Nov 4"))
        #expect(toolbox.answers.count == 4)
    }

    @Test("whenCheckingAModelSentence_Numbers_ShouldOnlyAllowNumbersPennyGave")
    func numbers() {
        let allowed = "Total: $1,883.35 (Your share · Nov 1–9 · 6 categories)\nHome $1,450.00 (77%)"
        #expect(AskService.isUsable("You've spent $1,883.35 so far, 77% on Home.", allowed: allowed))
        #expect(AskService.isUsable("Nov 1–9: $1,883.35 across 6 categories.", allowed: allowed))
        #expect(!AskService.isUsable("You've spent $1,883.36.", allowed: allowed))
        #expect(!AskService.isUsable("About 2,000 dollars.", allowed: allowed))
        #expect(!AskService.isUsable("", allowed: allowed))
        #expect(!AskService.isUsable("Two\nlines", allowed: allowed))
    }

    // MARK: The fallback: suggested questions without the model

    @Test("whenTheModelIsUnavailable_Suggestions_ShouldBeTheCardsFixedQuestions")
    func suggestions() {
        let suggestions = AskSuggestion.fixed(ledger, format: format)
        #expect(
            suggestions.map(\.title) == [
                "This month by category", "Biggest expense this year", "Trip total for Montréal weekend",
                "November compared with October", "Food & drinks this month",
            ])
        #expect(suggestions.map(\.id) == ["byCategory", "biggest", "trip", "compare", "category"])
    }

    @Test("whenASuggestionIsPicked_Answer_ShouldMapToItsQueryWithPennysFixedSentence")
    func fallbackMapping() {
        let suggestions = Dictionary(
            uniqueKeysWithValues: AskSuggestion.fixed(ledger, format: format).map { ($0.id, $0) })
        func sentence(_ id: String) -> (AskAnswer, String)? {
            guard let suggestion = suggestions[id],
                case .answer(let answer, let sentence) = AskService.answer(suggestion, ledger: ledger, format: format)
            else { return nil }
            return (answer, sentence)
        }
        #expect(
            sentence("byCategory")?.1
                == "You've spent $1,883.35 so far in November, and most of it, $1,450.00, went to Home.")
        #expect(sentence("biggest")?.1 == "Your biggest expense this year was Laptop, $1,899.00, on Mar 14.")
        #expect(sentence("trip")?.1 == "You spent $186.40 on Montréal weekend, Oct 3–5, across 4 expenses.")
        #expect(
            sentence("compare")?.1
                == "You've spent $1,883.35 so far in November, $126.95 more than the $1,756.40 in October.")
        #expect(sentence("category")?.1 == "You've spent $80.60 on Food & drinks this month, 4% of your spending.")
        #expect(sentence("trip")?.0.filters.tripId == "montreal")
    }

    @Test("whenAnAnswerIsShown_Text_ShouldGiveItsScopeAndWhatShowInActivityOpens")
    func scopeLines() {
        let text = AskSample.text
        let month = ledger.answer(.total(AskScope(period: .month(MonthKey(year: 2026, month: 11)!))))
        #expect(text.scopeLine(month) == "Your share · Nov 1–9 · 6 categories")
        #expect(text.activityLine(month) == "Expenses · November")
        #expect(text.working(month.query) == "Adding up November…")
        let trip = ledger.answer(.total(AskScope(period: .allTime, tripId: "montreal")))
        #expect(text.scopeLine(trip) == "Your share · Montréal weekend · Personal trip")
        #expect(text.activityLine(trip) == "Trip · Montréal weekend")
        let empty = ledger.answer(
            .total(AskScope(period: .month(MonthKey(year: 2026, month: 10)!), categoryId: "shopping")))
        #expect(text.sentence(empty) == "You didn't spend anything on Shopping in October.")
        #expect(text.scopeLine(empty) == "Your share · Oct 1–31 · no Shopping expenses")
        #expect(
            AskSuggestion.followUps(empty, text: text).map(\.title) == ["Shopping this year", "October by category"])
        #expect(
            AskSuggestion.followUps(month, text: text).map(\.title) == ["Compare with October", "Groceries this month"])
        #expect(AskSuggestion.followUps(trip, text: text).isEmpty)
    }

    @Test("whenPennyCouldntAnswer_Text_ShouldSayWhatItCanDoAndOfferTheWords")
    func cannotAnswer() {
        #expect(
            AskText.cannotAnswer("Will I go over budget next month?")
                == "Penny can total, compare and list what you've already spent. It can't predict what comes next.")
        #expect(
            AskText.cannotAnswer("Tell me a joke") == "Penny can total, compare and list what you've already spent.")
        #expect(AskText.searchWords("Will I go over budget next month?") == "budget")
        #expect(AskSuggestion.instead(ledger, format: format).map(\.id) == ["compare", "byCategory"])
    }

    @Test("whenTheModelIsUnavailable_Instructions_ShouldStillNameTodayAndTheLedgersNames")
    func instructions() {
        let text = AskService.instructions(ledger, format: format)
        #expect(text.contains("Today is November 9, 2026"))
        #expect(text.contains("Food & drinks"))
        #expect(text.contains("Montréal weekend"))
        #expect(text.contains("Apartment"))
        #expect(text.contains(AskService.cannotAnswerReply))
    }
}
