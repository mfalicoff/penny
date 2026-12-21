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
        public static let split = "purchase.split"
        public static let details = "purchase.details"
        public static let category = "purchase.category"
        public static let add = "purchase.add"
        public static let addNew = "purchase.addNew"
        public static let discard = "purchase.discard"
        // "Split with" in the sheet, once it goes to a household. The Split page is `AccessibilityID.Split`.
        public static let splitJustMe = "purchaseSplit.justMe"
        public static let splitPayer = "purchaseSplit.payer"
        public static let splitShare = "purchaseSplit.share"
        public static let splitAdd = "purchaseSplit.add"
        public static let splitMethod = "purchaseSplit.method"

        // "Receipt, repeat, trip" and From Inbox.
        public static let detailsScreen = "screen.purchaseDetails"
        public static let detailsBack = "purchaseDetails.back"
        public static let detailsDone = "purchaseDetails.done"
        public static let detailsReceipt = "purchaseDetails.receipt"
        public static let detailsRemoveReceipt = "purchaseDetails.removeReceipt"
        /// The attached receipt's name: opens the viewer.
        public static let detailsOpenReceipt = "purchaseDetails.openReceipt"
        public static let detailsReceiptPhoto = "purchaseDetails.receiptPhoto"
        public static let detailsReceiptFile = "purchaseDetails.receiptFile"
        public static let detailsReceiptInbox = "purchaseDetails.receiptInbox"
        public static let detailsReceiptHint = "purchaseDetails.receiptHint"
        public static let detailsDrop = "purchaseDetails.drop"
        public static let detailsRepeat = "purchaseDetails.repeat"
        public static let detailsNext = "purchaseDetails.next"
        public static let detailsNoTrip = "purchaseDetails.noTrip"
        public static let detailsNote = "purchaseDetails.note"
        public static let receiptInboxScreen = "screen.purchaseReceiptInbox"
        public static let receiptInboxClose = "purchaseReceiptInbox.close"
        /// Where a purchase in Done went.
        public static let doneDestination = "purchaseDone.destination"

        // Add all.
        public static let addAllTotal = "addAll.total"
        public static let addAllAdd = "addAll.add"
        public static let addAllClose = "addAll.close"

        // Settings › Shortcuts and a card's sheet.
        public static let openShortcuts = "shortcuts.open"
        public static let addCard = "shortcuts.addCard"
        public static let defaultCategory = "shortcuts.defaultCategory"
        /// The Apple Pay footer's note about a capture that saved nothing.
        public static let captureProblem = "shortcuts.captureProblem"
        public static let cardName = "cardSheet.name"
        public static let cardError = "cardSheet.error"
        public static let cardRemove = "cardSheet.remove"
        public static let cardConfirmRemove = "cardSheet.confirmRemove"
        public static let cardCancel = "cardSheet.cancel"
        public static let cardSave = "cardSheet.save"

        // Purchases from notifications (MAZ-297): the purchase sheet's Sources, Settings ›
        // Shortcuts' Notifications, each source's setup page, Apple Pay taps and Skipped notifications.
        public static let splitSources = "purchase.splitSources"
        public static let merged = "purchase.merged"
        public static let notificationSetupScreen = "screen.notificationSetup"
        public static let skippedScreen = "screen.skippedNotifications"
        public static let tapsScreen = "screen.applePayTaps"
        public static let skipped = "shortcuts.skipped"
        public static let taps = "shortcuts.taps"
        public static let clearSkipped = "skipped.clearAll"
        public static let setupStatus = "notificationSetup.status"
        public static let setupReads = "notificationSetup.reads"

        // Settings › Preferences.
        public static let nudge = "settings.purchaseNudge"
        public static let nudgeDetails = "settings.purchaseNudgeDetails"

        /// A purchase's row in the Inbox, by its id (`local:<key>` while it is on this device).
        public static func row(_ id: String) -> String { "inboxPurchase.\(id)" }
        /// A match in the purchase sheet: `purchase.match.receipt:<id>` or `purchase.match.entry:<id>`.
        public static func match(_ id: String) -> String { "purchase.match.\(id)" }
        public static func splitHousehold(_ id: String) -> String { "purchaseSplit.household.\(id)" }
        /// One of your own trips under "Receipt, repeat, trip", and an emailed receipt's Attach.
        public static func detailsTrip(_ id: String) -> String { "purchaseDetails.trip.\(id)" }
        public static func receiptInboxAttach(_ id: String) -> String { "purchaseReceiptInbox.attach.\(id)" }
        public static func addAllPurchase(_ id: String) -> String { "addAll.purchase.\(id)" }
        /// A mapped card, and a card seen in purchases, by its name's letters and digits, lower case.
        public static func card(_ key: String) -> String { "shortcuts.card.\(key)" }
        public static func seenCard(_ key: String) -> String { "shortcuts.seen.\(key)" }
        public static func cardAccount(_ id: String) -> String { "cardSheet.account.\(id)" }
        public static func cardSuggestion(_ key: String) -> String { "cardSheet.seen.\(key)" }
        /// A report of a merged purchase in its Sources, by its idempotency key.
        public static func source(_ key: String) -> String { "purchase.source.\(key)" }
        /// A notification source in Settings › Shortcuts: `wallet`, `wealthsimple`, `other`.
        public static func notificationSource(_ source: String) -> String { "shortcuts.notification.\(source)" }
        /// A skipped notification, by its id.
        public static func skippedRow(_ id: String) -> String { "skipped.row.\(id)" }

        static let all = [
            purchaseScreen, addAllScreen, shortcutsScreen, cardScreen, addAll, purchasesMore, setUpCapture,
            receiptEmail, detail, close, hero, error, title, date, account, rate, split, details,
            category, add, addNew, discard, splitJustMe, splitPayer, splitShare, splitAdd, splitMethod,
            detailsScreen, detailsBack,
            detailsDone, detailsReceipt, detailsRemoveReceipt, detailsOpenReceipt, detailsReceiptPhoto,
            detailsReceiptFile,
            detailsReceiptInbox, detailsReceiptHint, detailsDrop, detailsRepeat, detailsNext, detailsNoTrip,
            detailsNote, receiptInboxScreen, receiptInboxClose, doneDestination, addAllTotal,
            addAllAdd, addAllClose, openShortcuts, addCard, defaultCategory, captureProblem, cardName, cardError,
            cardRemove,
            cardConfirmRemove, cardCancel, cardSave, nudge, nudgeDetails, splitSources, merged, notificationSetupScreen,
            skippedScreen, tapsScreen, skipped, taps, clearSkipped, setupStatus, setupReads,
        ]
        static let prefixes = [
            "inboxPurchase.", "purchase.match.", "purchaseSplit.household.", "addAll.purchase.", "shortcuts.card.",
            "shortcuts.seen.", "cardSheet.account.", "cardSheet.seen.", "purchaseDetails.trip.",
            "purchaseReceiptInbox.attach.",
            "purchase.source.",
            "shortcuts.notification.", "skipped.row.",
        ]
    }
}
