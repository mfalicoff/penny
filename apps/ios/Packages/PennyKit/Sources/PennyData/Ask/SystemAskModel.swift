import Foundation
import FoundationModels
import PennyDomain

/// Ask Penny on Apple's on-device model (MAZ-298), through the Foundation Models framework (iOS
/// 26): a `LanguageModelSession` with Penny's four tools, whose arguments the model fills with
/// guided generation (`@Generable`). The model runs on the device: the question, the ledger names
/// in the instructions and the tools' results never leave it, and nothing here is logged.
/// One session per question, so no question is kept after its answer.
public struct SystemAskModel: AskLanguageModel {
    public init() {}

    /// Whether typed questions can use the model now, and if not, why.
    public static var availability: AskAvailability {
        switch SystemLanguageModel.default.availability {
        case .available: .available
        case .unavailable(.appleIntelligenceNotEnabled): .turnedOff
        case .unavailable(.modelNotReady): .downloading
        case .unavailable(.deviceNotEligible): .unsupported
        case .unavailable: .unsupported
        }
    }

    public func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
        try await Self.session(instructions, toolbox: toolbox).respond(to: question).content
    }

    /// The reply as it's written; the model calls its tools first, one after another.
    public func stream(to question: String, instructions: String, toolbox: AskToolbox)
        -> AsyncThrowingStream<String, any Error>
    {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in Self.session(instructions, toolbox: toolbox).streamResponse(to: question)
                    {
                        continuation.yield(snapshot.content)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            // Stop ends the session and every pending tool call.
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// One session per question, with Penny's query tools and the open-ended ones.
    static func session(_ instructions: String, toolbox: AskToolbox) -> LanguageModelSession {
        LanguageModelSession(
            model: .default,
            tools: [
                AskTotalTool(toolbox: toolbox), AskTopTool(toolbox: toolbox), AskCompareTool(toolbox: toolbox),
                AskListTool(toolbox: toolbox), AskSameDaysTool(toolbox: toolbox), AskTrendTool(toolbox: toolbox),
                AskRepeatingTool(toolbox: toolbox), AskTripsTool(toolbox: toolbox),
                AskHouseholdsTool(toolbox: toolbox), AskUnusualTool(toolbox: toolbox),
            ],
            instructions: instructions)
    }
}

// MARK: Guided arguments

@Generable
enum AskPeriodChoice: String {
    case thisMonth, lastMonth, thisYear, lastYear, allTime, month, year

    var name: AskPeriodName { AskPeriodName(rawValue: rawValue) ?? .thisMonth }
}

@Generable
enum AskKindChoice: String {
    case expense, income, investment

    var kind: EntryKind {
        switch self {
        case .expense: .expense
        case .income: .income
        case .investment: .investment
        }
    }
}

@Generable
enum AskRankChoice: String {
    case categories, merchants, expenses

    var dimension: AskDimension {
        switch self {
        case .categories: .category
        case .merchants: .merchant
        case .expenses: .entry
        }
    }
}

@Generable
struct AskTotalArguments {
    @Guide(
        description:
            "The period: thisMonth, lastMonth, thisYear, lastYear, allTime, month (a named month) or year (a named year). Ignored for a trip."
    )
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year, when period is month or year and the person named one")
    var year: Int?
    @Guide(description: "expense unless the person asks about income or investments")
    var kind: AskKindChoice?
    @Guide(description: "A category name, only if the person named a category")
    var category: String?
    @Guide(description: "A shop or merchant name, only if the person named one")
    var merchant: String?
    @Guide(description: "A trip name, only if the person named a trip")
    var trip: String?
    @Guide(description: "A household name, only if the person asked about a household's shared expenses")
    var household: String?
    @Guide(description: "An account or card name, only if the person named one")
    var account: String?
}

@Generable
struct AskTopArguments {
    @Guide(description: "What to rank: categories, merchants, or single expenses (the biggest expense)")
    var rank: AskRankChoice
    @Guide(description: "The period: thisMonth, lastMonth, thisYear, lastYear, allTime, month or year")
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year, when period is month or year and the person named one")
    var year: Int?
    @Guide(description: "How many to show, 1 to 10; 1 for \"the biggest\"")
    var count: Int?
}

@Generable
struct AskCompareArguments {
    @Guide(description: "The period asked about: thisMonth, lastMonth, thisYear, lastYear, month or year")
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year of period, if named")
    var year: Int?
    @Guide(description: "The period to compare with; leave empty for the period just before")
    var otherPeriod: AskPeriodChoice?
    @Guide(description: "The other month's number, 1 to 12, when otherPeriod is month")
    var otherMonth: Int?
    @Guide(description: "The other period's four-digit year, if named")
    var otherYear: Int?
    @Guide(description: "A category name, only if the person named one")
    var category: String?
}

@Generable
struct AskListArguments {
    @Guide(description: "The period: thisMonth, lastMonth, thisYear, lastYear, allTime, month or year")
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year, if named")
    var year: Int?
    @Guide(description: "A category name, only if the person named one")
    var category: String?
    @Guide(description: "A shop or merchant name, only if the person named one")
    var merchant: String?
    @Guide(description: "A trip name, only if the person named one")
    var trip: String?
    @Guide(description: "An account or card name, only if the person named one")
    var account: String?
}

// MARK: Tools

struct AskTotalTool: Tool {
    let toolbox: AskToolbox
    let name = "total"
    let description =
        "Adds up the person's spending (or income or investments) for a period, optionally for one category, merchant, trip, household or account, with its breakdown by category."

    func call(arguments: AskTotalArguments) async throws -> String {
        toolbox.run(
            AskRequest(
                .total, period: arguments.period.name, month: arguments.month, year: arguments.year,
                kind: arguments.kind?.kind, category: arguments.category, merchant: arguments.merchant,
                trip: arguments.trip, household: arguments.household, account: arguments.account))
    }
}

struct AskTopTool: Tool {
    let toolbox: AskToolbox
    let name = "top"
    let description =
        "Ranks the person's top spending categories, top merchants, or biggest single expenses in a period."

    func call(arguments: AskTopArguments) async throws -> String {
        toolbox.run(
            AskRequest(
                .top, period: arguments.period.name, month: arguments.month, year: arguments.year,
                dimension: arguments.rank.dimension, limit: arguments.count))
    }
}

struct AskCompareTool: Tool {
    let toolbox: AskToolbox
    let name = "compare"
    let description = "Compares the person's spending in a period with another period (the one before, unless named)."

    func call(arguments: AskCompareArguments) async throws -> String {
        toolbox.run(
            AskRequest(
                .compare, period: arguments.period.name, month: arguments.month, year: arguments.year,
                otherPeriod: arguments.otherPeriod?.name, otherMonth: arguments.otherMonth,
                otherYear: arguments.otherYear, category: arguments.category))
    }
}

struct AskListTool: Tool {
    let toolbox: AskToolbox
    let name = "list"
    let description =
        "Lists the person's latest expenses in a period, optionally for one category, merchant, trip or account."

    func call(arguments: AskListArguments) async throws -> String {
        toolbox.run(
            AskRequest(
                .list, period: arguments.period.name, month: arguments.month, year: arguments.year,
                category: arguments.category, merchant: arguments.merchant, trip: arguments.trip,
                account: arguments.account))
    }
}

// MARK: Open-ended tools (MAZ-298, open-ended questions)

@Generable
enum AskWindowChoice: String {
    case thisWeek, lastWeek, thisMonth, lastMonth

    var window: AskWindow { AskWindow(rawValue: rawValue) ?? .thisWeek }
}

@Generable
struct AskSameDaysArguments {
    @Guide(description: "The period asked about, usually thisMonth or thisYear")
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year, if named")
    var year: Int?
    @Guide(description: "The period to compare with; leave empty for the period just before")
    var otherPeriod: AskPeriodChoice?
    @Guide(description: "The other month's number, 1 to 12, when otherPeriod is month")
    var otherMonth: Int?
    @Guide(description: "A category name, to compare only that category")
    var category: String?
    @Guide(description: "A shop or merchant name, to compare only that merchant")
    var merchant: String?
}

@Generable
struct AskTrendArguments {
    @Guide(description: "A category name, or empty for all spending")
    var category: String?
    @Guide(description: "A shop or merchant name, or empty")
    var merchant: String?
    @Guide(description: "How many months, 3 to 12, ending with this month")
    var months: Int?
}

@Generable
struct AskNoArguments {
    @Guide(description: "Leave empty")
    var note: String?
}

@Generable
struct AskHouseholdsArguments {
    @Guide(description: "The period: thisMonth, lastMonth, thisYear, lastYear, allTime, month or year")
    var period: AskPeriodChoice
    @Guide(description: "The month's number, 1 to 12, when period is month")
    var month: Int?
    @Guide(description: "The four-digit year, if named")
    var year: Int?
}

@Generable
struct AskUnusualArguments {
    @Guide(description: "Where to look: thisWeek, lastWeek, thisMonth or lastMonth")
    var window: AskWindowChoice
}

struct AskSameDaysTool: Tool {
    let toolbox: AskToolbox
    let name = "compareSameDays"
    let description =
        "Compares a period so far with the same days of another period (this month so far against the same days last month), with every category's change. Use it to explain why spending went up or down."

    func call(arguments: AskSameDaysArguments) async throws -> String {
        toolbox.probe(
            .sameDays(
                period: arguments.period.name, month: arguments.month, year: arguments.year,
                other: arguments.otherPeriod?.name, otherMonth: arguments.otherMonth, category: arguments.category,
                merchant: arguments.merchant))
    }
}

struct AskTrendTool: Tool {
    let toolbox: AskToolbox
    let name = "trend"
    let description =
        "Shows a category, a merchant or all spending month by month, with each month's change and the average. Use it to see what grew."

    func call(arguments: AskTrendArguments) async throws -> String {
        toolbox.probe(
            .trend(category: arguments.category, merchant: arguments.merchant, months: arguments.months ?? 6))
    }
}

struct AskRepeatingTool: Tool {
    let toolbox: AskToolbox
    let name = "repeatingCharges"
    let description =
        "Lists the person's repeating charges (subscriptions, bills, shared ones) with what each costs a month and any price change."

    func call(arguments: AskNoArguments) async throws -> String { toolbox.probe(.repeating) }
}

struct AskTripsTool: Tool {
    let toolbox: AskToolbox
    let name = "tripTotals"
    let description = "Gives every trip's total, length and cost a day, to compare trips."

    func call(arguments: AskNoArguments) async throws -> String { toolbox.probe(.trips) }
}

struct AskHouseholdsTool: Tool {
    let toolbox: AskToolbox
    let name = "householdTotals"
    let description = "Gives each household's shared expenses in a period, at the person's share."

    func call(arguments: AskHouseholdsArguments) async throws -> String {
        toolbox.probe(.households(period: arguments.period.name, month: arguments.month, year: arguments.year))
    }
}

struct AskUnusualTool: Tool {
    let toolbox: AskToolbox
    let name = "unusualEntries"
    let description =
        "Finds expenses far from what the person usually spends at the same place or in the same category."

    func call(arguments: AskUnusualArguments) async throws -> String {
        toolbox.probe(.unusual(arguments.window.window))
    }
}
