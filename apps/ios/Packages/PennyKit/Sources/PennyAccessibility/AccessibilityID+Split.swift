extension AccessibilityID {
    /// The Split view (`screen.split`): where an expense goes, who paid and the shares. The
    /// Inbox's purchase sheet, Add entry and the shared expense form all open the same one.
    public enum Split {
        /// iPad, pushed beside the Inbox: back to the purchase sheet.
        public static let back = "split.back"
        /// As a sheet over a form: closes without applying.
        public static let cancel = "split.cancel"
        public static let done = "split.done"
        /// Add to › Just me.
        public static let justMe = "split.justMe"
        /// Just me's mode (All mine, Equally, Amount, Percent), head count, typed share.
        public static let mode = "split.mode"
        public static let people = "split.people"
        /// The head count's steps (`PeopleCounter` passes them down, so they aren't in `all`).
        public static let peopleIncrement = "split.people.increment"
        public static let peopleDecrement = "split.people.decrement"
        public static let input = "split.input"
        /// A household's mode: Equally, Amounts, Percent.
        public static let sharedMode = "split.sharedMode"
        /// "Your share · in your spending".
        public static let share = "split.share"
        public static let note = "split.note"
        public static let error = "split.error"
        public static let leftToAssign = "split.leftToAssign"
        public static let addsUp = "split.addsUp"

        /// Add to › a household or shared trip, by its id.
        public static func household(_ id: String) -> String { "split.household.\(id)" }
        /// Who paid (a member id), and each member's share.
        public static func paidBy(_ id: String) -> String { "split.paidBy.\(id)" }
        public static func member(_ id: String) -> String { "split.member.\(id)" }
        public static func field(_ id: String) -> String { "split.field.\(id)" }

        static let all = [
            back, cancel, done, justMe, mode, people, input, sharedMode, share,
            note, error, leftToAssign, addsUp,
        ]
        static let prefixes = ["split.household.", "split.paidBy.", "split.member.", "split.field."]
    }
}
