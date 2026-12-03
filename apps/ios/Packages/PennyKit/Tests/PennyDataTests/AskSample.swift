import Foundation
import PennyData
import PennyDomain

/// The seeded ledger of the Ask Penny tests (MAZ-298): the cards' made-up sample. Max on Monday,
/// Nov 9, 2026, in CAD. November so far is the Insights card's $1,883.35 (Home $1,450.00, which is
/// Max's share of the Apartment rent, Groceries $158.77, Transport $156.00, Food & drinks $80.60,
/// Shopping $24.99, Entertainment $12.99); October holds the Montréal weekend (Oct 3–5, $186.40)
/// and no Shopping. Every name and amount is made up.
enum AskSample {
    static func date(_ text: String) -> CalendarDate { CalendarDate(text) ?? .earliest }

    static let today = date("2026-11-09")

    static let categories = [
        LedgerCategory(id: "home", name: "Home", icon: "home-outline", color: "#3B82F6", kind: .expense),
        LedgerCategory(id: "groceries", name: "Groceries", icon: "basket-outline", color: "#14A39A", kind: .expense),
        LedgerCategory(id: "transport", name: "Transport", icon: "bus-outline", color: "#64748B", kind: .expense),
        LedgerCategory(id: "food", name: "Food & drinks", icon: "cafe-outline", color: "#E0559B", kind: .expense),
        LedgerCategory(id: "shopping", name: "Shopping", icon: "bag-handle-outline", color: "#A47551", kind: .expense),
        LedgerCategory(
            id: "fun", name: "Entertainment", icon: "musical-notes-outline", color: "#7A8F3B", kind: .expense),
        LedgerCategory(id: "salary", name: "Salary", icon: "cash-outline", color: "#1F8A4C", kind: .income),
        LedgerCategory(
            id: "invest", name: "Investments", icon: "trending-up-outline", color: "#5B5BD6", kind: .investment),
    ]

    static func entry(
        _ id: String, _ title: String, _ category: String, _ share: Int64, _ day: String, kind: EntryKind = .expense,
        total: Int64? = nil, account: String = "visa", trip: String? = nil
    ) -> LedgerEntry {
        LedgerEntry(
            id: id, title: title, kind: kind, total: total ?? share, share: share, categoryId: category,
            accountId: account, tripId: trip, date: date(day))
    }

    static let ledger = Ledger(
        currency: .cad,
        accounts: [
            PaymentAccount(id: "chequing", name: "Main chequing", type: .bank),
            PaymentAccount(id: "visa", name: "Visa", type: .credit),
        ],
        trips: [
            Trip(id: "montreal", name: "Montréal weekend", startDate: date("2026-10-03"), endDate: date("2026-10-05"))
        ],
        categories: categories,
        transactions: [
            entry("groceries-1", "Groceries", "groceries", 48_90, "2026-11-09", account: "chequing"),
            entry("coffee", "Coffee with Mira", "food", 6_40, "2026-11-09", total: 12_80),
            entry("transit", "Transit pass", "transport", 62_00, "2026-11-06"),
            entry("tfsa", "TFSA contribution", "invest", 200_00, "2026-11-06", kind: .investment, account: "chequing"),
            entry("metro-1", "Metro", "groceries", 109_87, "2026-11-04", account: "chequing"),
            entry("uber", "Uber", "transport", 94_00, "2026-11-03"),
            entry("dinner-nov", "Dinner at Chez Lou", "food", 74_20, "2026-11-07"),
            entry("socks", "Socks", "shopping", 24_99, "2026-11-02"),
            entry("streaming", "Streaming", "fun", 12_99, "2026-11-01"),
            entry("payday", "Payday", "salary", 3_200_00, "2026-11-01", kind: .income, account: "chequing"),
            // Income dated after today: expected, never counted (MAZ-136).
            entry("payday-2", "Payday", "salary", 3_200_00, "2026-11-15", kind: .income, account: "chequing"),
            entry("metro-oct", "Metro", "groceries", 120_00, "2026-10-20", account: "chequing"),
            entry("train", "Train to Montréal", "transport", 54_00, "2026-10-03", trip: "montreal"),
            entry("bagels", "Bagels and coffee", "food", 14_40, "2026-10-04", trip: "montreal"),
            entry("museum", "Museum tickets", "fun", 46_00, "2026-10-04", trip: "montreal"),
            entry("chez-lou", "Dinner at Chez Lou", "food", 72_00, "2026-10-04", trip: "montreal"),
            entry("laptop", "Laptop", "shopping", 1_899_00, "2026-03-14"),
        ])

    /// Max's share of the Apartment rent, as the household projection sends it.
    static let shared = ["2026-11-01", "2026-10-01"].enumerated().map { index, day in
        SharedExpenseShare(
            id: "rent-\(index)", householdId: "apartment", currency: .cad, title: "Rent", date: date(day),
            total: 2_900_00, share: 1_450_00,
            category: .init(name: "Home", icon: "home-outline", color: "#3B82F6"), householdName: "Apartment",
            payer: .you)
    }

    static var report: LedgerReport { LedgerReport(ledger: ledger, shared: shared) }
    static var askLedger: AskLedger { AskLedger(report: report, today: today) }
    static let format = AskFormat(currency: "CAD", today: today, locale: Locale(identifier: "en_CA"))
    static var text: AskText { AskText(ledger: askLedger, format: format) }
}
