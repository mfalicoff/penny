import Foundation
import PennyData
import PennyDomain
import Testing

@testable import PennyUI

/// A notification center that records what the purchases reminder and the badge ask of it.
actor FakeNudgeCenter: PurchaseNudgeCenter {
    var current: PushPermission
    let answer: Bool
    private(set) var prompts = 0
    private(set) var pending: [String: (body: String, when: DateComponents, badge: Int)] = [:]
    private(set) var badges: [Int] = []

    init(permission: PushPermission, answer: Bool = true) {
        current = permission
        self.answer = answer
    }

    func permission() async -> PushPermission { current }

    func requestPermission() async -> Bool {
        prompts += 1
        current = answer ? .allowed : .denied
        return answer
    }

    func pendingIdentifiers() async -> [String] { Array(pending.keys) }

    func schedule(identifier: String, body: String, at when: DateComponents, badge: Int) async throws {
        pending[identifier] = (body, when, badge)
    }

    func removePending(_ identifiers: [String]) async {
        for id in identifiers { pending[id] = nil }
    }

    func setBadge(_ count: Int) async { badges.append(count) }

    func revoke() { current = .denied }
}

/// The evening purchases reminder, the app icon's count and the words of the Inbox and Siri
/// (MAZ-291), decided without a view.
@Suite("Purchases reminder and Inbox words")
@MainActor
struct PurchaseNudgeTests {
    static func defaults() throws -> UserDefaults {
        let name = "penny.tests.nudge.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    /// 2026-11-08 at `hour` in Toronto.
    static func instant(hour: Int, day: Int = 8) throws -> (Date, Calendar) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        let date = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour)))
        return (date, calendar)
    }

    static func purchase(_ merchant: String, _ amount: Int64, _ currency: String = "CAD") -> WirePurchaseInboxItem {
        WirePurchaseInboxItem(
            id: merchant, merchant: merchant, amount: amount, currency: currency, card: "Visa", capturedAt: 0,
            createdAt: 0)
    }

    static let waiting = [purchase("Mill St. Coffee", 675), purchase("Esso", 6230), purchase("Steam", 3499, "USD")]

    @Test("whenTurnedOnWithPurchasesWaiting_Nudge_ShouldAskOnceAndScheduleTonightAt8PM")
    func turnsOn() async throws {
        let center = FakeNudgeCenter(permission: .notDetermined)
        let nudge = PurchaseNudge(defaults: try Self.defaults(), center: center)
        #expect(!nudge.notifies)
        let (now, calendar) = try Self.instant(hour: 15)
        await nudge.setNotifies(true, waiting: Self.waiting, home: "CAD", now: now, calendar: calendar)
        #expect(nudge.notifies)
        #expect(await center.prompts == 1)
        let scheduled = try #require(await center.pending[PurchaseNudge.identifier])
        #expect(scheduled.body == "3 purchases to review")
        #expect(scheduled.when.hour == 20)
        #expect(scheduled.when.day == 8)
        // After 8 PM it moves to tomorrow evening.
        let (late, _) = try Self.instant(hour: 21)
        await nudge.reschedule(waiting: Self.waiting, home: "CAD", now: late, calendar: calendar)
        #expect(await center.pending[PurchaseNudge.identifier]?.when.day == 9)
    }

    @Test("whenNothingWaits_Nudge_ShouldScheduleNothing")
    func onlyWhenWaiting() async throws {
        let center = FakeNudgeCenter(permission: .allowed)
        let nudge = PurchaseNudge(defaults: try Self.defaults(), center: center)
        let (now, _) = try Self.instant(hour: 15)
        await nudge.setNotifies(true, waiting: Self.waiting, home: "CAD", now: now)
        #expect(await center.pending.count == 1)
        await nudge.reschedule(waiting: [], home: "CAD", now: now)
        #expect(await center.pending.isEmpty)
        // Off removes it too.
        await nudge.reschedule(waiting: Self.waiting, home: "CAD", now: now)
        await nudge.setNotifies(false, waiting: Self.waiting, home: "CAD", now: now)
        #expect(await center.pending.isEmpty)
        #expect(!nudge.notifies)
    }

    @Test("whenNotificationsAreDenied_Nudge_ShouldStayOffAndSayWhy")
    func denied() async throws {
        let center = FakeNudgeCenter(permission: .notDetermined, answer: false)
        let nudge = PurchaseNudge(defaults: try Self.defaults(), center: center)
        let (now, _) = try Self.instant(hour: 15)
        await nudge.setNotifies(true, waiting: Self.waiting, home: "CAD", now: now)
        #expect(!nudge.notifies)
        #expect(nudge.permissionDenied)
        #expect(await center.pending.isEmpty)
    }

    @Test("whenMerchantsAndAmountsAreChosen_Nudge_ShouldNameTheFirstTwo")
    func details() async throws {
        #expect(PurchaseNudge.body(Self.waiting, home: "CAD", details: false) == "3 purchases to review")
        let body = PurchaseNudge.body(Self.waiting, home: "CAD", details: true)
        #expect(body.hasPrefix("3 purchases to review: Mill St. Coffee "))
        #expect(body.contains("Esso "))
        #expect(body.hasSuffix(" and 1 more"))
        #expect(!body.contains("Steam"))
        #expect(PurchaseNudge.body([Self.waiting[0]], home: "CAD", details: false) == "1 purchase to review")
    }

    @Test("whenTheCountChanges_Badge_ShouldBeSentOnce")
    func badge() async throws {
        let center = FakeNudgeCenter(permission: .allowed)
        let nudge = PurchaseNudge(defaults: try Self.defaults(), center: center)
        await nudge.setBadge(6)
        await nudge.setBadge(6)
        await nudge.setBadge(0)
        #expect(await center.badges == [6, 0])
    }

    @Test("whenThePreviewHasNoCenter_Nudge_ShouldOfferNothing")
    func noCenter() async throws {
        let nudge = PurchaseNudge(defaults: nil, center: nil)
        #expect(!nudge.offersNotification)
        let (now, _) = try Self.instant(hour: 15)
        await nudge.setNotifies(true, waiting: Self.waiting, home: "CAD", now: now)
        #expect(!nudge.notifies)
    }

    // MARK: Words

    @Test("whenAPurchaseIsListed_PurchaseText_ShouldSayWhenLikeTheCards")
    func when() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Toronto"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9, minute: 41)))
        func millis(_ day: Int, _ hour: Int, _ minute: Int) throws -> Int64 {
            let date = try #require(
                calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute)))
            return Int64(date.timeIntervalSince1970 * 1000)
        }
        #expect(PurchaseText.listWhen(try millis(8, 18, 40), now: now, calendar: calendar) == "Yesterday")
        #expect(PurchaseText.shortWhen(try millis(9, 8, 5), now: now, calendar: calendar) == "Today")
        #expect(PurchaseText.capturedWhen(try millis(8, 18, 40), now: now, calendar: calendar).hasPrefix("Yesterday, "))
        #expect(PurchaseText.emailed(try millis(9, 8, 6), now: now).hasPrefix("Emailed today, "))
        #expect(
            PurchaseText.suggestionReason(
                .init(category: Ledger.defaultCategories[0], source: .last), merchant: "Steam")
                == "Suggested from your last Steam entry")
        #expect(
            PurchaseText.tripDates(WireHouseholdTrip(startDate: "2026-11-12", endDate: "2026-11-19")).hasSuffix("–19"))
    }

    @Test("whenSiriAddedAnEntry_ShortcutText_ShouldReadLikeTheResultCard")
    func siriMeta() {
        let today = CalendarDate(year: 2026, month: 11, day: 9) ?? .earliest
        let entry = LedgerEntry(
            id: "e", title: "Coffee", kind: .expense, total: 675, share: 675, categoryId: "food", date: today)
        let food = Ledger.defaultCategories.first { $0.id == "food" }
        let visa = PaymentAccount(id: "visa", name: "Visa", type: .credit)
        #expect(ShortcutText.meta(entry, category: food, account: visa, today: today) == "Today · Food & drinks · Visa")
        #expect(ShortcutText.meta(entry, category: nil, account: visa, today: today) == "Today · Visa")
        #expect(ShortcutsText.cards(0) == nil)
        #expect(ShortcutsText.cards(2) == "2 cards")
    }
}
