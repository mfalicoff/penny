extension AccessibilityID {
    /// Apple Pay purchases in the Inbox, Add all, the purchase sheet, Settings › Shortcuts and the
    /// purchases reminder (MAZ-291). The Inbox screen itself keeps `ReceiptInbox`'s identifiers.
    public enum PurchaseInbox {
        public static let purchaseScreen = "screen.purchase"
        public static let addAllScreen = "screen.addAll"
        public static let shortcutsScreen = "screen.shortcuts"
        public static let cardScreen = "screen.cardSheet"

        // The Inbox list.
        public static let addAll = "inbox.addAll"
        public static let purchasesMore = "inbox.purchasesMore"
        public static let setUpCapture = "inbox.setUpCapture"
        public static let receiptEmail = "inbox.receiptEmail"
        /// The iPad pane beside the list.
        public static let detail = "inbox.detail"

        // The purchase sheet.
        public static let close = "purchase.close"
        public static let hero = "purchase.hero"
        public static let error = "purchase.error"
        public static let title = "purchase.title"
        public static let date = "purchase.date"
        public static let account = "purchase.account"
        public static let rate = "purchase.rate"
        public static let rateField = "purchase.rateField"
        public static let rateSave = "purchase.rateSave"
        public static let split = "purchase.split"
        public static let details = "purchase.details"
        public static let trip = "purchase.trip"
        public static let note = "purchase.note"
        public static let category = "purchase.category"
        public static let add = "purchase.add"
        public static let addNew = "purchase.addNew"
        public static let discard = "purchase.discard"
        public static let splitJustMe = "purchaseSplit.justMe"
        public static let splitPayer = "purchaseSplit.payer"
        public static let splitShare = "purchaseSplit.share"
        public static let splitAdd = "purchaseSplit.add"

        // Add all.
        public static let addAllTotal = "addAll.total"
        public static let addAllAdd = "addAll.add"
        public static let addAllClose = "addAll.close"

        // Settings › Shortcuts and a card's sheet.
        public static let openShortcuts = "shortcuts.open"
        public static let addCard = "shortcuts.addCard"
        public static let defaultCategory = "shortcuts.defaultCategory"
        public static let cardName = "cardSheet.name"
        public static let cardError = "cardSheet.error"
        public static let cardRemove = "cardSheet.remove"
        public static let cardConfirmRemove = "cardSheet.confirmRemove"
        public static let cardCancel = "cardSheet.cancel"
        public static let cardSave = "cardSheet.save"

        // Settings › Preferences.
        public static let nudge = "settings.purchaseNudge"
        public static let nudgeDetails = "settings.purchaseNudgeDetails"

        /// A purchase's row in the Inbox, by its id (`local:<key>` while it is on this device).
        public static func row(_ id: String) -> String { "inboxPurchase.\(id)" }
        /// A match in the purchase sheet: `purchase.match.receipt:<id>` or `purchase.match.entry:<id>`.
        public static func match(_ id: String) -> String { "purchase.match.\(id)" }
        public static func splitHousehold(_ id: String) -> String { "purchaseSplit.household.\(id)" }
        public static func addAllPurchase(_ id: String) -> String { "addAll.purchase.\(id)" }
        /// A mapped card, and a card seen in purchases, by its name's letters and digits, lower case.
        public static func card(_ key: String) -> String { "shortcuts.card.\(key)" }
        public static func seenCard(_ key: String) -> String { "shortcuts.seen.\(key)" }
        public static func cardAccount(_ id: String) -> String { "cardSheet.account.\(id)" }
        public static func cardSuggestion(_ key: String) -> String { "cardSheet.seen.\(key)" }

        static let all = [
            purchaseScreen, addAllScreen, shortcutsScreen, cardScreen, addAll, purchasesMore, setUpCapture,
            receiptEmail, detail, close, hero, error, title, date, account, rate, rateField, rateSave, split, details,
            trip, note, category, add, addNew, discard, splitJustMe, splitPayer, splitShare, splitAdd, addAllTotal,
            addAllAdd, addAllClose, openShortcuts, addCard, defaultCategory, cardName, cardError, cardRemove,
            cardConfirmRemove, cardCancel, cardSave, nudge, nudgeDetails,
        ]
        static let prefixes = [
            "inboxPurchase.", "purchase.match.", "purchaseSplit.household.", "addAll.purchase.", "shortcuts.card.",
            "shortcuts.seen.", "cardSheet.account.", "cardSheet.seen.",
        ]
    }
}
