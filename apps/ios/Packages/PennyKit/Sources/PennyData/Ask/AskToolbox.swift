import Foundation
public import PennyDomain
import Synchronization

/// A tool call as the model makes it (MAZ-298): which query, the period in words, and the names the
/// question used. The model fills these through guided generation; Penny resolves the names
/// against the ledger, computes the answer and returns its numbers as text. Tests build these by
/// hand in place of a model.
public struct AskRequest: Hashable, Sendable {
    public enum Tool: String, Hashable, Sendable, CaseIterable {
        case total, top, compare, list
    }

    public var tool: Tool
    public var period: AskPeriodName
    public var month: Int?
    public var year: Int?
    /// A comparison's other period; the period before `period` when nil.
    public var otherPeriod: AskPeriodName?
    public var otherMonth: Int?
    public var otherYear: Int?
    public var kind: EntryKind?
    /// What `top` ranks: categories (the default), merchants or single entries.
    public var dimension: AskDimension?
    public var category: String?
    public var merchant: String?
    public var trip: String?
    public var household: String?
    public var account: String?
    public var limit: Int?

    public init(
        _ tool: Tool, period: AskPeriodName, month: Int? = nil, year: Int? = nil, otherPeriod: AskPeriodName? = nil,
        otherMonth: Int? = nil, otherYear: Int? = nil, kind: EntryKind? = nil, dimension: AskDimension? = nil,
        category: String? = nil, merchant: String? = nil, trip: String? = nil, household: String? = nil,
        account: String? = nil, limit: Int? = nil
    ) {
        self.tool = tool
        self.period = period
        self.month = month
        self.year = year
        self.otherPeriod = otherPeriod
        self.otherMonth = otherMonth
        self.otherYear = otherYear
        self.kind = kind
        self.dimension = dimension
        self.category = category
        self.merchant = merchant
        self.trip = trip
        self.household = household
        self.account = account
        self.limit = limit
    }
}

/// The tools' side of one question: resolves each call, computes it with `AskLedger`, keeps the
/// answers, and gives the model their numbers as text. Every amount the model may say is in
/// `transcript`; `AskService` checks its sentence against it. Nothing here is logged or kept
/// after the question.
public final class AskToolbox: Sendable {
    public let ledger: AskLedger
    public let text: AskText
    private struct State {
        var answers: [AskAnswer] = []
        var requests: [AskRequest] = []
        var transcript: [String] = []
    }
    private let state = Mutex(State())
    /// Told each query the model chooses, before Penny computes it (the working card names its period).
    private let progress: @Sendable (AskQuery) -> Void

    public init(ledger: AskLedger, format: AskFormat, progress: @escaping @Sendable (AskQuery) -> Void = { _ in }) {
        self.ledger = ledger
        self.progress = progress
        text = AskText(ledger: ledger, format: format)
    }

    /// Every call so far, in order (the tests check which queries a question chose).
    public var requests: [AskRequest] { state.withLock { $0.requests } }
    /// Every answer computed so far; the last one is shown.
    public var answers: [AskAnswer] { state.withLock { $0.answers } }
    /// Every result given to the model.
    public var transcript: [String] { state.withLock { $0.transcript } }

    /// Runs one call and returns what the model reads.
    public func run(_ request: AskRequest) -> String {
        let output: String
        switch query(request) {
        case .success(let query):
            progress(query)
            let answer = ledger.answer(query)
            output = describe(answer)
            state.withLock {
                $0.answers.append(answer)
                $0.transcript.append(output)
            }
        case .failure(let problem):
            output = problem.text
            state.withLock { $0.transcript.append(output) }
        }
        state.withLock { $0.requests.append(request) }
        return output
    }

    struct Problem: Error {
        let text: String
    }

    func names(_ values: [String]) -> String {
        values.isEmpty ? "none" : values.prefix(30).map { "“\($0)”" }.joined(separator: ", ")
    }

    /// The query a call asks for, or what the model should know to call again.
    func query(_ request: AskRequest) -> Result<AskQuery, Problem> {
        guard let period = ledger.period(request.period, month: request.month, year: request.year) else {
            return .failure(Problem(text: "That period needs a month (1–12) or a year. Call the tool again."))
        }
        var scope = AskScope(period: period, kind: request.kind ?? .expense)
        if let name = clean(request.category) {
            guard let category = ledger.category(named: name, kind: scope.kind) else {
                let known = ledger.report.categories.filter { $0.kind == scope.kind }.map(\.name)
                return .failure(
                    Problem(text: "Penny has no category called “\(name)”. Its categories: \(names(known))."))
            }
            scope.categoryId = category.id
            scope.kind = category.kind
        }
        if let name = clean(request.trip) {
            guard let trip = ledger.trip(named: name) else {
                return .failure(
                    Problem(
                        text:
                            "Penny has no trip called “\(name)”. Its trips: \(names(ledger.report.ledger.trips.map(\.name)))."
                    ))
            }
            scope.tripId = trip.id
            scope.kind = .expense
        }
        if let name = clean(request.merchant) {
            guard ledger.merchant(named: name) != nil else {
                let top = Merchants.totals(ledger.report.recorded).prefix(15).map(\.name)
                return .failure(Problem(text: "No expense title matches “\(name)”. Frequent merchants: \(names(top))."))
            }
            scope.merchant = name
        }
        if let name = clean(request.household) {
            guard let household = ledger.household(named: name) else {
                return .failure(
                    Problem(
                        text:
                            "Penny has no household called “\(name)”. Its households: \(names(ledger.households.map(\.name)))."
                    ))
            }
            scope.householdId = household.id
        }
        if let name = clean(request.account) {
            guard let account = ledger.account(named: name) else {
                return .failure(
                    Problem(
                        text:
                            "Penny has no account called “\(name)”. Its accounts: \(names(ledger.report.ledger.accounts.map(\.name)))."
                    ))
            }
            scope.accountId = account.id
        }
        let limit = min(max(request.limit ?? 5, 1), AskLedger.entryLimit)
        switch request.tool {
        case .total: return .success(.total(scope))
        case .top: return .success(.top(request.dimension ?? .category, scope, limit: limit))
        case .list:
            return .success(
                .list(scope, limit: min(max(request.limit ?? AskLedger.entryLimit, 1), AskLedger.entryLimit)))
        case .compare:
            let other: ActivityFilters.Period? =
                if let name = request.otherPeriod {
                    ledger.period(name, month: request.otherMonth, year: request.otherYear)
                } else {
                    AskLedger.previous(scope.period)
                }
            guard let other, other != scope.period else {
                return .failure(Problem(text: "A comparison needs two different periods. Call the tool again."))
            }
            return .success(.compare(scope, with: other))
        }
    }

    func clean(_ name: String?) -> String? {
        guard let name else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The answer as the model reads it: Penny's sentence, the total and its scope, and the rows.
    func describe(_ answer: AskAnswer) -> String {
        let money = text.format.money
        var lines = [
            "Penny's sentence: \(text.sentence(answer))",
            "Total: \(money(answer.total)) (\(text.scopeLine(answer)))",
        ]
        if !answer.rows.isEmpty {
            lines.append(
                "Breakdown: "
                    + answer.rows.prefix(10).map { "\($0.name) \(money($0.amount)) (\($0.percent)%)" }
                    .joined(separator: "; "))
        }
        if !answer.entries.isEmpty {
            lines.append(
                "Entries: "
                    + answer.entries.prefix(10).map { "\($0.title) \(money($0.share)) on \(text.format.day($0.date))" }
                    .joined(separator: "; "))
        }
        lines.append("Use only these amounts, exactly as written. Penny shows them under your sentence.")
        return lines.joined(separator: "\n")
    }
}
