extension AccessibilityID {
    /// Ask Penny (MAZ-298): the Ask button on Activity's search field, Ask's results area (the
    /// suggested questions, the answer card, Show in Activity, follow-ups, I couldn't answer that)
    /// and the fallback's note.
    public enum Ask {
        /// The sparkles button at the trailing end of the search field; selected while Ask is on.
        public static let button = "ask.button"
        /// "Ask Penny · answered on this iPhone" or "· suggested questions".
        public static let header = "ask.header"
        /// The question in quotes, over its answer.
        public static let question = "ask.question"
        /// The answer card while Penny works it out.
        public static let working = "ask.working"
        /// The answer card: its sentence, total, scope and breakdown.
        public static let answer = "ask.answer"
        public static let sentence = "ask.sentence"
        public static let total = "ask.total"
        public static let scope = "ask.scope"
        public static let breakdown = "ask.breakdown"
        /// Show in Activity, which opens the answer's filters.
        public static let showInActivity = "ask.showInActivity"
        /// I couldn't answer that, and its Search for the words.
        public static let cannotAnswer = "ask.cannotAnswer"
        public static let searchWords = "ask.searchWords"
        /// The fallback's note (Apple Intelligence off, unsupported or downloading).
        public static let unavailable = "ask.unavailable"
        /// iPad: the detail column while Ask is on and no entry is selected.
        public static let detail = "ask.detail"

        /// A suggested question, by its id: `ask.suggestion.byCategory`, `ask.suggestion.trip`.
        public static func suggestion(_ id: String) -> String { "ask.suggestion.\(id)" }
        /// A follow-up chip under an answer, by its id: `ask.followUp.compare`.
        public static func followUp(_ id: String) -> String { "ask.followUp.\(id)" }
        /// A breakdown bar, by category id or merchant key.
        public static func row(_ id: String) -> String { "ask.row.\(Overview.segment(id))" }

        static let all = [
            button, header, question, working, answer, sentence, total, scope, breakdown, showInActivity,
            cannotAnswer, searchWords, unavailable, detail,
        ]
        static let prefixes = ["ask.suggestion.", "ask.followUp.", "ask.row."]
    }

    /// The answer chips Show in Activity opens (MAZ-298): a trip, an account, a household or a
    /// merchant, each removable.
    public enum ActivityAnswerScope {
        public static let trip = "activity.activeFilter.trip"
        public static let account = "activity.activeFilter.account"
        public static let household = "activity.activeFilter.household"
        public static let merchant = "activity.activeFilter.merchant"

        static let all = [trip, account, household, merchant]
    }
}
