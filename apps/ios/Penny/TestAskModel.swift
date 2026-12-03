#if PENNY_TEST_CONTROLS
    import Foundation
    import PennyData
    import PennyDomain

    /// Ask Penny's stand-in model for UI tests and card captures (`PENNY_TEST_ASK=scripted`,
    /// MAZ-298): the simulator's on-device model can't be scripted, so a few fixed questions map to
    /// Penny's real tools, and anything else can't be answered. A structured question gets Penny's
    /// own sentence; an open-ended one chains the open-ended tools and writes its answer from
    /// their results, so every figure in it checks (and "Anything unusual" adds one that doesn't,
    /// for the guardrail's note). Debug only, like every test control.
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

        /// The open-ended questions it knows: the cards' four.
        enum Open {
            case why, cutBack, unusual, trips
        }

        static func open(_ question: String) -> Open? {
            let words = SearchText.normalize(question)
            if words.hasPrefix("why") { return .why }
            if words.contains("cut back") { return .cutBack }
            if words.contains("unusual") { return .unusual }
            if words.contains("other trips") { return .trips }
            return nil
        }

        func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
            // Penny's rewrite request: the stand-in can't do better, so the sentence is dropped.
            if question.hasPrefix("Rewrite") {
                return question.split(separator: "\n").dropFirst().map { line in
                    String(line.drop { $0 != " " }.dropFirst()).components(separatedBy: " (leave out:").first ?? ""
                }.joined(separator: "\n")
            }
            if let open = Self.open(question) { return Self.answer(open, toolbox: toolbox) }
            let outputs = Self.requests(question).map(toolbox.run)
            guard let output = outputs.last else { return AskService.cannotAnswerReply }
            let prefix = "Penny's sentence: "
            return output.split(separator: "\n").first { $0.hasPrefix(prefix) }.map {
                String($0.dropFirst(prefix.count))
            }
                ?? AskService.cannotAnswerReply
        }

        /// Streams an open-ended answer a few words at a time, as the model does.
        func stream(to question: String, instructions: String, toolbox: AskToolbox)
            -> AsyncThrowingStream<String, any Error>
        {
            AsyncThrowingStream { continuation in
                let task = Task {
                    do {
                        let reply = try await respond(to: question, instructions: instructions, toolbox: toolbox)
                        var text = ""
                        for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                            try Task.checkCancellation()
                            text += (text.isEmpty ? "" : " ") + word
                            continuation.yield(text)
                            try await Task.sleep(for: .milliseconds(15))
                        }
                        continuation.finish()
                    } catch {
                        continuation.finish(throwing: error)
                    }
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }

        // MARK: Open-ended answers, from the tools' results

        static func answer(_ open: Open, toolbox: AskToolbox) -> String {
            switch open {
            case .why: why(toolbox)
            case .cutBack: cutBack(toolbox)
            case .unusual: unusual(toolbox)
            case .trips: trips(toolbox)
            }
        }

        static func signed(_ percent: Int?) -> String {
            guard let percent else { return "" }
            return " (\(percent < 0 ? "\u{2212}" : "+")\(abs(percent))%)"
        }

        /// The month so far against the same days of last month, and the two categories that moved most.
        static func why(_ toolbox: AskToolbox) -> String {
            let ledger = toolbox.ledger
            let format = toolbox.text.format
            let month = MonthKey(format.today)
            _ = toolbox.probe(.sameDays(period: .thisMonth))
            guard let previous = month.shifted(by: -1),
                let same = ledger.sameDays(AskScope(period: .month(month)), with: .month(previous))
            else { return AskService.cannotAnswerReply }
            let moved = same.rows.filter { $0.amount != ($0.previous ?? 0) }.prefix(2)
            for row in moved { _ = toolbox.probe(.sameDays(period: .thisMonth, category: row.name)) }
            let difference = same.total - same.previousTotal
            var text =
                "You've spent \(format.money(same.total)) so far in \(format.month(month)), "
                + "\(format.money(abs(difference))) \(difference >= 0 ? "more" : "less") than by this point in "
                + "\(format.month(previous))\(signed(ReviewPercent.change(after: same.total, before: same.previousTotal)))."
            let parts = moved.map { "\($0.name), \(format.money($0.amount)) against \(format.money($0.previous ?? 0))" }
            if !parts.isEmpty {
                text += "\n\nMost of it is " + parts.joined(separator: ", and ") + "."
            }
            if let same = same.rows.first(where: { $0.amount > 0 && $0.amount == $0.previous }) {
                text += " \(same.name) didn't change."
            }
            return text
        }

        /// Last month's largest categories, how they grew, and the repeating charges.
        static func cutBack(_ toolbox: AskToolbox) -> String {
            let ledger = toolbox.ledger
            let format = toolbox.text.format
            let month = MonthKey(format.today)
            guard let previous = month.shifted(by: -1) else { return AskService.cannotAnswerReply }
            _ = toolbox.run(AskRequest(.top, period: .lastMonth, limit: 4))
            let top = ledger.answer(.top(.category, AskScope(period: .month(previous)), limit: 4)).rows
                .filter { $0.icon != "home-outline" }.prefix(2)
            var paragraphs: [String] = []
            for row in top {
                _ = toolbox.probe(.trend(category: row.name, months: 3))
                let points = ledger.trend(AskScope(period: .allTime, categoryId: row.id), months: 3)
                guard points.count == 3 else { continue }
                let last = points[1]
                let before = points[0]
                var sentence =
                    "\(row.name) came to \(format.money(last.amount)) in \(format.month(last.month))"
                if before.amount > 0 {
                    sentence +=
                        ", against \(format.money(before.amount)) in \(format.month(before.month))"
                        + signed(ReviewPercent.change(after: last.amount, before: before.amount))
                }
                sentence += ". So far this month it's \(format.money(points[2].amount))."
                paragraphs.append(sentence)
            }
            _ = toolbox.probe(.repeating)
            let charges = ledger.repeating()
            let active = charges.filter(\.active)
            if !active.isEmpty {
                let total = active.reduce(Int64(0)) { $0 + $1.monthly }
                let named = active.prefix(4).map { "\($0.title) \(format.money($0.share))" }.joined(separator: ", ")
                paragraphs.append("Repeating charges add up to \(format.money(total)) a month: \(named).")
            }
            if let paused = charges.first(where: { !$0.active }) {
                paragraphs.append("\(paused.title) is paused, so it isn't costing you anything right now.")
            }
            paragraphs.append("Those are the places where a change would show most in your entries.")
            return paragraphs.joined(separator: "\n\n")
        }

        /// The week's unusual entries, or its largest one; and a figure no tool gave (the guardrail's note).
        static func unusual(_ toolbox: AskToolbox) -> String {
            let ledger = toolbox.ledger
            let format = toolbox.text.format
            _ = toolbox.probe(.unusual(.thisWeek))
            let from = format.today.adding(days: -6)
            var text: String
            if let found = ledger.unusual(from: from, to: format.today).first {
                text =
                    "One entry stands out: \(found.entry.title) on \(format.weekday(found.entry.date)), "
                    + "\(format.money(found.entry.share)), far above your usual there, \(format.money(found.usual))."
            } else {
                // The tool gives the model the month's ten newest expenses.
                _ = toolbox.run(AskRequest(.list, period: .thisMonth, limit: 10))
                let week = toolbox.answers.last?.entries.prefix(10).filter { $0.date >= from }
                    .max { $0.share < $1.share }
                guard let week else { return "Nothing stands out this week." }
                text =
                    "Your largest expense this week was \(week.title) on \(format.weekday(week.date)), "
                    + "\(format.money(week.share))."
            }
            // Made up on purpose: Penny can't confirm it, so it's left out with the note.
            text += " That's 4.4 times what you usually spend there."
            text += "\n\nEverything else this week is close to what you usually spend."
            return text
        }

        /// Every trip's total and cost a day.
        static func trips(_ toolbox: AskToolbox) -> String {
            let format = toolbox.text.format
            _ = toolbox.probe(.trips)
            let trips = toolbox.ledger.tripTotals().filter { $0.count > 0 }
            guard !trips.isEmpty else { return AskService.cannotAnswerReply }
            return trips.prefix(3).map {
                "\($0.trip.name) cost \(format.money($0.total)) over \($0.days) days, \(format.money($0.perDay)) a day."
            }.joined(separator: " ")
        }
    }

    /// Holds every typed question in its working state (`PENNY_TEST_ASK=hold`), so the working
    /// cards can be captured with animations off: a structured question after choosing this
    /// month's total (`iphone-ask-thinking`), an open-ended one after comparing the month with
    /// the last and checking two categories (`iphone-ask-investigating`).
    struct HoldingAskModel: AskLanguageModel {
        func respond(to question: String, instructions: String, toolbox: AskToolbox) async throws -> String {
            if ScriptedAskModel.open(question) != nil {
                let format = toolbox.text.format
                let month = MonthKey(format.today)
                _ = toolbox.probe(.sameDays(period: .thisMonth))
                if let previous = month.shifted(by: -1),
                    let same = toolbox.ledger.sameDays(AskScope(period: .month(month)), with: .month(previous))
                {
                    for row in same.rows.prefix(2) {
                        _ = toolbox.probe(.sameDays(period: .thisMonth, category: row.name))
                    }
                }
            } else {
                _ = toolbox.run(AskRequest(.total, period: .thisMonth))
            }
            try await Task.sleep(for: .seconds(3600))
            return AskService.cannotAnswerReply
        }
    }
#endif
