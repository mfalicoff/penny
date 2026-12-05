extension AccessibilityID {
    /// Households, shared expenses, payments, invites and history (MAZ-75). Screens reuse
    /// `screen.shared`, `screen.household` and `screen.householdExpense`; rows end in the
    /// model id (`household.expense.<expense id>`, `household.member.<user id>`, a suggestion
    /// as `<from user id>-<to user id>`, an overdue month as `YYYY-MM`).
    public enum Households {
        public enum Screen {
            public static let start = "screen.householdStart"
            public static let invite = "screen.invite"
            public static let scanner = "screen.inviteScanner"
            public static let expenseForm = "screen.sharedExpenseForm"
            public static let recordShare = "screen.recordShare"
            public static let recordMonthly = "screen.recordMonthly"
            public static let paymentStale = "screen.paymentStale"
            public static let history = "screen.householdHistory"
            /// Invite by email (MAZ-124).
            public static let inviteEmail = "screen.inviteEmail"

            static let all = [
                start, invite, scanner, expenseForm, recordShare, recordMonthly, paymentStale, history, inviteEmail,
            ]
        }

        // The Shared tab.
        public static let create = "shared.create"
        public static let join = "shared.join"
        public static let overall = "shared.overall"
        public static let listNotice = "shared.notice"
        /// The toolbar + (New household, Join with a code).
        public static let add = "shared.add"
        public static func row(_ id: String) -> String { "shared.household.\(id)" }

        // Create or join.
        public static let startMode = "householdStart.mode"
        public static let startIntro = "householdStart.intro"
        public static let name = "householdStart.name"
        public static let currency = "householdStart.currency"
        public static let createButton = "householdStart.create"
        public static let code = "householdStart.code"
        /// Clears the code (shown while one is typed, `iphone-join-code`).
        public static let clearCode = "householdStart.clearCode"
        public static let joinButton = "householdStart.joinButton"
        public static let scan = "householdStart.scan"
        public static let startError = "householdStart.error"
        public static let otherServer = "householdStart.otherServer"
        public static let useOtherServer = "householdStart.useOtherServer"
        public static let startClose = "householdStart.close"

        // A household.
        public static let balance = "household.balance"
        public static let recordPayment = "household.recordPayment"
        public static let addExpense = "household.addExpense"
        public static let section = "household.section"
        public static let history = "household.history"
        /// The toolbar … menu: History or Invite when the bar has no room, then Rename, Leave and Archive.
        public static let more = "household.more"
        public static let month = "household.month"
        public static let previousMonth = "household.previousMonth"
        public static let nextMonth = "household.nextMonth"
        public static let readOnly = "household.readOnly"
        public static let notice = "household.notice"
        public static let invite = "household.invite"
        public static let inviteCreate = "household.inviteCreate"
        public static let leave = "household.leave"
        public static let archive = "household.archive"
        public static let rename = "household.rename"
        public static let monthlyNote = "household.monthlyNote"
        /// The iPad header's "November · $3,180.50 in shared expenses".
        public static let monthTotal = "household.monthTotal"
        /// iPad: the selected expense beside the list, and its link to the full page.
        public static let selectedExpense = "household.selectedExpense"
        public static let selectedExpenseOpen = "household.selectedExpenseOpen"
        public static func expense(_ id: String) -> String { "household.expense.\(id)" }
        public static func member(_ userId: String) -> String { "household.member.\(userId)" }
        public static func balanceRow(_ userId: String) -> String { "household.balanceRow.\(userId)" }
        public static func suggestion(from: String, to: String) -> String { "household.suggestion.\(from)-\(to)" }
        public static func overdue(_ month: String) -> String { "household.overdue.\(month)" }
        public static func removeMember(_ userId: String) -> String { "household.removeMember.\(userId)" }

        // The invite.
        public static let inviteCode = "invite.code"
        public static let inviteQR = "invite.qr"
        public static let inviteExpires = "invite.expires"
        public static let inviteShare = "invite.share"
        public static let inviteCopy = "invite.copy"
        public static let inviteNew = "invite.new"
        public static let inviteDone = "invite.done"
        // Invite by email (MAZ-124); rows end in the invitation id.
        public static let inviteEmailAddress = "inviteEmail.address"
        public static let inviteEmailSend = "inviteEmail.send"
        public static let inviteEmailClose = "inviteEmail.close"
        public static let inviteEmailError = "inviteEmail.error"
        public static let inviteEmailEmpty = "inviteEmail.empty"
        public static let inviteEmailShareCode = "inviteEmail.shareCode"
        public static func inviteEmailRow(_ id: String) -> String { "inviteEmail.row.\(id)" }
        public static func inviteEmailMore(_ id: String) -> String { "inviteEmail.more.\(id)" }

        // The camera scanner.
        public static let scannerPreview = "scanner.preview"
        public static let scannerDenied = "scanner.denied"
        public static let scannerTypeCode = "scanner.typeCode"
        public static let scannerClose = "scanner.close"

        // A shared expense.
        public static let expenseTotal = "sharedExpense.total"
        public static let expenseShare = "sharedExpense.yourShare"
        public static let expenseEdit = "sharedExpense.edit"
        public static let expenseDelete = "sharedExpense.delete"
        public static let expenseHistory = "sharedExpense.history"
        public static let expenseMore = "sharedExpense.more"
        public static let expenseRule = "sharedExpense.rule"
        /// The Receipt row of a shared expense with a receipt.
        public static let expenseReceipt = "sharedExpense.receipt"
        public static func share(_ userId: String) -> String { "sharedExpense.share.\(userId)" }
        public static func markPaid(_ userId: String) -> String { "sharedExpense.markPaid.\(userId)" }

        // The shared expense form.
        public static let formAmount = "sharedForm.amount"
        public static let formTitle = "sharedForm.title"
        public static let formDate = "sharedForm.date"
        public static let formMode = "sharedForm.mode"
        public static let formYourShare = "sharedForm.yourShare"
        public static let formAccount = "sharedForm.account"
        public static let formNote = "sharedForm.note"
        public static let formRepeat = "sharedForm.repeat"
        public static let formSave = "sharedForm.save"
        public static let formClose = "sharedForm.close"
        public static let formCategory = "sharedForm.category"
        public static let formActive = "sharedForm.active"
        public static let formProblem = "sharedForm.problem"
        public static let formError = "sharedForm.error"
        public static let formReviewLatest = "sharedForm.reviewLatest"
        public static let formRestoredDraft = "sharedForm.restoredDraft"
        public static let formKeepDraft = "sharedForm.keepDraft"
        public static let formDiscard = "sharedForm.discard"
        /// The rows laid out like Add entry's: household, who paid, the split and details.
        public static let formHousehold = "sharedForm.household"
        public static let formPaidBy = "sharedForm.paidBy"
        public static let formSplit = "sharedForm.splitRow"
        public static let formDetails = "sharedForm.details"
        public static func payer(_ userId: String) -> String { "sharedForm.payer.\(userId)" }
        public static func split(_ userId: String) -> String { "sharedForm.split.\(userId)" }

        // Recording payments.
        public static let recordShareConfirm = "recordShare.confirm"
        public static let recordShareExplanation = "recordShare.explanation"
        public static let recordMonthlyConfirm = "recordMonthly.confirm"
        public static let recordMonthlyExplanation = "recordMonthly.explanation"
        public static let paymentError = "payment.error"
        public static let paymentAmount = "payment.amount"
        public static let staleOld = "paymentStale.old"
        public static let staleNew = "paymentStale.new"
        public static let staleReview = "paymentStale.review"
        public static let staleBy = "paymentStale.by"

        // History.
        public static let historyEmpty = "history.empty"
        public static let historySubtitle = "history.subtitle"
        public static func historyFilter(_ rawValue: String) -> String { "history.filter.\(rawValue)" }
        public static func historyEvent(_ id: String) -> String { "history.event.\(id)" }

        static let all =
            Screen.all + [
                create, join, overall, listNotice, add, monthTotal, selectedExpense, selectedExpenseOpen, paymentAmount,
                historySubtitle, startMode, startIntro, name, currency, createButton, code,
                joinButton, scan, clearCode,
                startError, otherServer, useOtherServer, startClose, balance, recordPayment, addExpense, section,
                history, month, previousMonth, nextMonth, readOnly, notice, invite, inviteCreate, more, leave,
                archive, rename,
                monthlyNote, inviteCode, inviteQR, inviteExpires, inviteShare, inviteCopy, inviteNew, inviteDone,
                inviteEmailAddress, inviteEmailSend, inviteEmailClose, inviteEmailError, inviteEmailEmpty,
                inviteEmailShareCode,
                scannerPreview,
                scannerDenied, scannerTypeCode, scannerClose, expenseTotal, expenseShare, expenseEdit, expenseDelete,
                expenseReceipt,
                expenseMore, expenseRule,
                expenseHistory, formAmount, formTitle, formDate, formMode, formYourShare, formAccount, formNote,
                formRepeat, formSave, formClose, formCategory, formActive, formProblem, formError, formReviewLatest,
                formRestoredDraft,
                formKeepDraft, formDiscard, formHousehold, formPaidBy, formSplit, formDetails,
                recordShareConfirm, recordShareExplanation, recordMonthlyConfirm,
                recordMonthlyExplanation, paymentError, staleOld, staleNew, staleReview, staleBy, historyEmpty,
            ]
        static let prefixes = [
            "shared.household.", "household.expense.", "household.member.", "household.balanceRow.",
            "household.suggestion.",
            "household.overdue.", "household.removeMember.", "sharedExpense.share.",
            "sharedExpense.markPaid.", "sharedForm.payer.", "sharedForm.split.", "history.filter.", "history.event.",
        ]
    }
}
