extension AccessibilityID {
    /// The household and trip receipt (MAZ-296): the button on a household's or shared trip's page,
    /// and the receipt sheet with its month, Receipt and Subtotals, the paper and the actions.
    public enum HouseholdReceipt {
        /// The receipt button in the household's or trip's navigation bar (toolbar on iPad).
        public static let button = "household.receipt"
        public static let screen = "screen.householdReceipt"
        public static let close = "householdReceipt.close"
        /// The share button at the top (and Share image… on iPad): one long PNG.
        public static let share = "householdReceipt.share"
        public static let shareImage = "householdReceipt.shareImage"
        /// The month menu of a household (its value is the month); "Whole trip" for a trip.
        public static let month = "householdReceipt.month"
        public static let wholeTrip = "householdReceipt.wholeTrip"
        /// Receipt and Subtotals.
        public static let slip = "householdReceipt.slip"
        /// The paper on screen, with everything it prints as its value.
        public static let paper = "householdReceipt.paper"
        /// "Add to PDF and print": Subtotals as a second page.
        public static let subtotalsPage = "householdReceipt.subtotalsPage"
        public static let print = "householdReceipt.print"
        public static let savePDF = "householdReceipt.savePDF"
        public static let excel = "householdReceipt.excel"
        /// "No shared expenses in June": an empty month.
        public static let empty = "householdReceipt.empty"
        public static let failure = "householdReceipt.failure"

        static let all = [
            button, screen, close, share, shareImage, month, wholeTrip, slip, paper, subtotalsPage, print, savePDF,
            excel, empty, failure,
        ]
    }
}
