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
        let session = LanguageModelSession(
            model: .default,
            tools: [
                AskTotalTool(toolbox: toolbox), AskTopTool(toolbox: toolbox), AskCompareTool(toolbox: toolbox),
                AskListTool(toolbox: toolbox),
            ],
            instructions: instructions)
        return try await session.respond(to: question).content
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
