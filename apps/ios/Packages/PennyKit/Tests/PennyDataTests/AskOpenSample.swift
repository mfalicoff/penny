import Foundation
import PennyData
import PennyDomain

/// The seeded ledger of the open-ended Ask Penny tests (MAZ-298): the open-ended cards' made-up
/// sample, on top of `AskSample`. Max on Monday, Nov 9, 2026, in CAD. November so far is still
/// $1,883.35, but its $94.00 ride is Taxi Coop (Nov 4), far above the usual $21.40 (the median of
/// the six rides before). Oct 1–9 adds up to $1,732.70 (Home $1,450.00, Groceries $96.30,
/// Food & drinks $86.40, Transport $54.00, Entertainment $46.00). The repeating charges are
/// Internet $65.00, the Transit pass $62.00, Netflix $16.99 (up from $15.49) and Streaming $8.00 as
/// your share in Apartment; the Gym is paused. Lisbon (Nov 12–19) hasn't started. Every name and
/// amount is made up.
enum AskOpenSample {

    static func ride(_ id: String, _ share: Int64, _ day: String) -> LedgerEntry {
        AskSample.entry(id, "Taxi Coop", "transport", share, day)
    }

    static func netflix(_ day: String) -> LedgerEntry {
        var netflix = AskSample.entry("netflix-\(day)", "Netflix", "fun", 15_49, day)
        netflix.recurringId = "netflix"
        return netflix
    }

    static let ledger: Ledger = {
        var ledger = AskSample.ledger
        ledger.transactions.removeAll { $0.id == "uber" }
        ledger.transactions += [
            ride("taxi-nov", 94_00, "2026-11-04"),
            ride("taxi-1", 21_40, "2026-09-02"), ride("taxi-2", 19_80, "2026-09-15"),
            ride("taxi-3", 23_10, "2026-09-28"), ride("taxi-4", 21_40, "2026-10-12"),
            ride("taxi-5", 22_00, "2026-10-16"), ride("taxi-6", 20_50, "2026-10-25"),
            AskSample.entry("metro-early", "Metro", "groceries", 96_30, "2026-10-06", account: "chequing"),
            netflix("2026-09-15"), netflix("2026-10-15"),
        ]
        ledger.trips.append(
            Trip(
                id: "lisbon", name: "Lisbon", startDate: AskSample.date("2026-11-12"),
                endDate: AskSample.date("2026-11-19")))
        func rule(_ id: String, _ title: String, _ category: String, _ share: Int64, active: Bool = true)
            -> RecurringRule
        {
            RecurringRule(
                id: id, title: title, kind: .expense, total: share, share: share, categoryId: category,
                accountId: "visa", date: AskSample.date("2026-01-15"), frequency: .monthly,
                nextDate: AskSample.date("2026-11-15"),
                anchorDay: 15, active: active)
        }
        ledger.recurring = [
            rule("internet", "Internet", "home", 65_00), rule("transit-pass", "Transit pass", "transport", 62_00),
            rule("netflix", "Netflix", "fun", 16_99), rule("gym", "Gym", "fun", 40_00, active: false),
        ]
        return ledger
    }()

    /// Max's share of the Apartment rent, and of the household's Streaming, which repeats.
    static let shared: [SharedExpenseShare] =
        AskSample.shared
        + ["2026-09-20", "2026-10-20"].enumerated().map { index, day in
            var share = SharedExpenseShare(
                id: "streaming-\(index)", householdId: "apartment", currency: .cad, title: "Streaming",
                date: AskSample.date(day), total: 16_00, share: 8_00,
                category: .init(name: "Entertainment", icon: "musical-notes-outline", color: "#7A8F3B"),
                householdName: "Apartment", payer: .you)
            share.recurringId = "streaming"
            return share
        }

    static var report: LedgerReport { LedgerReport(ledger: ledger, shared: shared) }
    static var askLedger: AskLedger { AskLedger(report: report, today: AskSample.today) }
    static let format = AskSample.format
}
