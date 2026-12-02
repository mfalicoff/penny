#if PENNY_TEST_CONTROLS
    import Foundation
    import PennyData
    import PennyDomain

    /// Ask Penny's stand-in model for UI tests and card captures (`PENNY_TEST_ASK=scripted`,
    /// MAZ-298): the simulator's on-device model can't be scripted, so a few fixed questions map to
    /// Penny's real tools, and anything else can't be answered. It replies with Penny's own
    /// sentence. Debug only, like every test control.
    struct ScriptedAskModel: AskLanguageModel {
        static func requests(_ question: String) -> [AskRequest] {
            let words = SearchText.normalize(question)
            let months = [
                "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
                "november", "december",
            ]
            let month = months.firstIndex { words.contains($0) }.map { $0 + 1 }
            let period: AskPeriodName = month == nil ? (words.contains("year") ? .thisYear : .thisMonth) : .month
            if words.contains("budget") || words.contains("will ") || words.contains("next") { return [] }
            if words.contains("trip") || words.contains("montreal") {
                return [AskRequest(.total, period: .allTime, trip: "weekend")]
            }
            if words.contains("compare") {
                return [AskRequest(.compare, period: period, month: month)]
            }
            if words.contains("biggest") {
                return [AskRequest(.top, period: period, month: month, dimension: .entry, limit: 5)]
            }
            for category in ["shopping", "groceries", "food", "transport", "home", "entertainment", "fun", "travel"]
            where words.contains(category) {
                return [AskRequest(.total, period: period, month: month, category: category)]
            }
            if words.contains("spend") || words.contains("category") {
                return [AskRequest(.total, period: period, month: month)]
            }
            return []
        }

        func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
            let outputs = Self.requests(question).map(toolbox.run)
            guard let output = outputs.last else { return AskService.cannotAnswerReply }
            let prefix = "Penny's sentence: "
            return output.split(separator: "\n").first { $0.hasPrefix(prefix) }.map {
                String($0.dropFirst(prefix.count))
            }
                ?? AskService.cannotAnswerReply
        }
    }

    /// Chooses this month's total, then holds every typed question in its working state (`PENNY_TEST_ASK=hold`), so the working card
    /// (`iphone-ask-thinking`) can be captured with animations off.
    struct HoldingAskModel: AskLanguageModel {
        func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
            _ = toolbox.run(AskRequest(.total, period: .thisMonth))
            try await Task.sleep(for: .seconds(3600))
            return AskService.cannotAnswerReply
        }
    }
#endif
