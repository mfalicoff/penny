public import Foundation
public import PennyDomain

/// Everything the household screens ask the server (MAZ-75). A protocol so view models are
/// tested without a network and previews show fixture data; the app uses `APIHouseholdService`.
public protocol HouseholdService: Sendable {
    func households() async throws -> [WireHousehold]
    func household(id: String) async throws -> WireHouseholdDetail
    func createHousehold(name: String, currency: Currency, timezoneOffsetMinutes: Int) async throws -> WireHousehold
    func joinHousehold(code: InviteCode, timezoneOffsetMinutes: Int) async throws -> WireHousehold
    func renameHousehold(id: String, name: String) async throws -> WireHousehold
    func createInvite(householdId: String) async throws -> WireInvite
    func leaveHousehold(id: String) async throws
    func removeMember(householdId: String, userId: String) async throws
    func archiveHousehold(id: String) async throws

    /// Shared trips (MAZ-76): a household with a travel range.
    func createTrip(
        name: String, currency: String, startDate: PennyDomain.CalendarDate, endDate: PennyDomain.CalendarDate,
        timezoneOffsetMinutes: Int
    ) async throws -> WireHousehold
    func updateTrip(id: String, name: String, startDate: PennyDomain.CalendarDate, endDate: PennyDomain.CalendarDate)
        async throws
        -> WireHousehold

    func sharedExpenses(householdId: String, month: MonthKey?) async throws -> [WireSharedExpense]
    func sharedExpense(householdId: String, id: String) async throws -> WireSharedExpense
    func createSharedExpense(householdId: String, _ input: WireExpenseInput) async throws -> WireSharedExpense
    func updateSharedExpense(householdId: String, id: String, _ input: WireExpenseInput) async throws
        -> WireSharedExpense
    func deleteSharedExpense(householdId: String, id: String, revision: Int) async throws
    func recordSharePayment(householdId: String, expenseId: String, fromUserId: String, revision: Int) async throws
        -> WireSharedExpense

    func monthRecap(householdId: String, month: MonthKey) async throws -> WireMonthRecap
    func recordMonthlyPayment(householdId: String, month: MonthKey, transfer: WireTransfer) async throws
        -> WireReimbursement
    /// A shared trip settles as a whole: its balances and suggestions across every month.
    func tripSettlement(householdId: String) async throws -> WireTripSettlement
    func recordTripPayment(householdId: String, transfer: WireTransfer) async throws -> WireReimbursement
    func householdAudit(householdId: String, expenseId: String?) async throws -> [WireAuditEvent]

    func sharedRules(householdId: String) async throws -> [WireSharedRule]
    func createSharedRule(householdId: String, _ input: WireRuleInput) async throws -> WireSharedRule
    func updateSharedRule(householdId: String, id: String, _ input: WireRuleInput) async throws -> WireSharedRule
    func deleteSharedRule(householdId: String, id: String, revision: Int) async throws

    /// Invitations by email (MAZ-124). Default: the server sends no email (404).
    func emailInvites(householdId: String) async throws -> [WireEmailInvite]
    func sendEmailInvite(householdId: String, email: String) async throws -> WireEmailInvite
    func resendEmailInvite(householdId: String, inviteId: String) async throws -> WireEmailInvite
    func revokeEmailInvite(householdId: String, inviteId: String) async throws

    /// Whether receipt `id` is still on the server (`GET /api/receipts/{id}`, false on 404).
    /// Asked only after a shared save was refused for its receipt (MAZ-199).
    func receiptExists(id: String) async throws -> Bool
}

extension HouseholdService {
    public func emailInvites(householdId: String) async throws -> [WireEmailInvite] { throw APIError.emailOff }
    public func sendEmailInvite(householdId: String, email: String) async throws -> WireEmailInvite {
        throw APIError.emailOff
    }
    public func resendEmailInvite(householdId: String, inviteId: String) async throws -> WireEmailInvite {
        throw APIError.emailOff
    }
    public func revokeEmailInvite(householdId: String, inviteId: String) async throws { throw APIError.emailOff }
    /// A service that can't tell says the receipt is there, so the refusal stands.
    public func receiptExists(id: String) async throws -> Bool { true }
}

extension APIError {
    /// The 404 a server answers while it sends no email (MAZ-124).
    static let emailOff = APIError.notFound(message: "This server doesn't send email.", code: .mailDisabled)
}

/// The signed-in account's households, straight from the API. A 401 ends the session it was
/// made with (`sessionExpired`, `AuthController.sessionDidExpire(for:)`), as receipts and the
/// ledger do, so the app asks to sign in again instead of only showing the message.
public struct APIHouseholdService: HouseholdService {
    private let client: APIClient
    private let sessionExpired: (@MainActor @Sendable () -> Void)?

    public init(client: APIClient, sessionExpired: (@MainActor @Sendable () -> Void)? = nil) {
        self.client = client
        self.sessionExpired = sessionExpired
    }

    private func call<Value>(_ request: () async throws -> Value) async throws -> Value {
        try await SessionExpiry.run(sessionExpired, request)
    }

    public func households() async throws -> [WireHousehold] { try await call { try await client.households() } }
    public func receiptExists(id: String) async throws -> Bool {
        try await call { try await client.receiptExists(id: id) }
    }
    public func household(id: String) async throws -> WireHouseholdDetail {
        try await call { try await client.household(id: id) }
    }
    public func createHousehold(name: String, currency: Currency, timezoneOffsetMinutes: Int) async throws
        -> WireHousehold
    {
        try await call {
            try await client.createHousehold(
                name: name, currency: currency, timezoneOffsetMinutes: timezoneOffsetMinutes)
        }
    }
    public func joinHousehold(code: InviteCode, timezoneOffsetMinutes: Int) async throws -> WireHousehold {
        try await call { try await client.joinHousehold(code: code, timezoneOffsetMinutes: timezoneOffsetMinutes) }
    }
    public func renameHousehold(id: String, name: String) async throws -> WireHousehold {
        try await call { try await client.renameHousehold(id: id, name: name) }
    }
    public func createInvite(householdId: String) async throws -> WireInvite {
        try await call { try await client.createInvite(householdId: householdId) }
    }
    public func leaveHousehold(id: String) async throws { try await call { try await client.leaveHousehold(id: id) } }
    public func removeMember(householdId: String, userId: String) async throws {
        try await call { try await client.removeMember(householdId: householdId, userId: userId) }
    }
    public func archiveHousehold(id: String) async throws {
        try await call { try await client.archiveHousehold(id: id) }
    }
    public func emailInvites(householdId: String) async throws -> [WireEmailInvite] {
        try await call { try await client.emailInvites(householdId: householdId) }
    }
    public func sendEmailInvite(householdId: String, email: String) async throws -> WireEmailInvite {
        try await call { try await client.sendEmailInvite(householdId: householdId, email: email) }
    }
    public func resendEmailInvite(householdId: String, inviteId: String) async throws -> WireEmailInvite {
        try await call { try await client.resendEmailInvite(householdId: householdId, inviteId: inviteId) }
    }
    public func revokeEmailInvite(householdId: String, inviteId: String) async throws {
        try await call { try await client.revokeEmailInvite(householdId: householdId, inviteId: inviteId) }
    }
    public func createTrip(
        name: String, currency: String, startDate: PennyDomain.CalendarDate, endDate: PennyDomain.CalendarDate,
        timezoneOffsetMinutes: Int
    ) async throws -> WireHousehold {
        try await call {
            try await client.createTrip(
                name: name, currency: currency, startDate: startDate, endDate: endDate,
                timezoneOffsetMinutes: timezoneOffsetMinutes)
        }
    }
    public func updateTrip(
        id: String, name: String, startDate: PennyDomain.CalendarDate, endDate: PennyDomain.CalendarDate
    ) async throws
        -> WireHousehold
    {
        try await call { try await client.updateTrip(id: id, name: name, startDate: startDate, endDate: endDate) }
    }

    public func sharedExpenses(householdId: String, month: MonthKey?) async throws -> [WireSharedExpense] {
        try await call { try await client.sharedExpenses(householdId: householdId, month: month) }
    }
    public func sharedExpense(householdId: String, id: String) async throws -> WireSharedExpense {
        try await call { try await client.sharedExpense(householdId: householdId, id: id) }
    }
    public func createSharedExpense(householdId: String, _ input: WireExpenseInput) async throws -> WireSharedExpense {
        try await call { try await client.createSharedExpense(householdId: householdId, input) }
    }
    public func updateSharedExpense(householdId: String, id: String, _ input: WireExpenseInput) async throws
        -> WireSharedExpense
    {
        try await call { try await client.updateSharedExpense(householdId: householdId, id: id, input) }
    }
    public func deleteSharedExpense(householdId: String, id: String, revision: Int) async throws {
        try await call { try await client.deleteSharedExpense(householdId: householdId, id: id, revision: revision) }
    }
    public func recordSharePayment(householdId: String, expenseId: String, fromUserId: String, revision: Int)
        async throws -> WireSharedExpense
    {
        try await call {
            try await client.recordSharePayment(
                householdId: householdId, expenseId: expenseId, fromUserId: fromUserId, revision: revision)
        }
    }

    public func monthRecap(householdId: String, month: MonthKey) async throws -> WireMonthRecap {
        try await call { try await client.monthRecap(householdId: householdId, month: month) }
    }
    public func recordMonthlyPayment(householdId: String, month: MonthKey, transfer: WireTransfer) async throws
        -> WireReimbursement
    {
        try await call {
            try await client.recordMonthlyPayment(householdId: householdId, month: month, transfer: transfer)
        }
    }
    public func tripSettlement(householdId: String) async throws -> WireTripSettlement {
        try await call { try await client.tripSettlement(householdId: householdId) }
    }
    public func recordTripPayment(householdId: String, transfer: WireTransfer) async throws -> WireReimbursement {
        try await call { try await client.recordTripPayment(householdId: householdId, transfer: transfer) }
    }
    public func householdAudit(householdId: String, expenseId: String?) async throws -> [WireAuditEvent] {
        try await call { try await client.householdAudit(householdId: householdId, expenseId: expenseId) }
    }

    public func sharedRules(householdId: String) async throws -> [WireSharedRule] {
        try await call { try await client.sharedRules(householdId: householdId) }
    }
    public func createSharedRule(householdId: String, _ input: WireRuleInput) async throws -> WireSharedRule {
        try await call { try await client.createSharedRule(householdId: householdId, input) }
    }
    public func updateSharedRule(householdId: String, id: String, _ input: WireRuleInput) async throws
        -> WireSharedRule
    {
        try await call { try await client.updateSharedRule(householdId: householdId, id: id, input) }
    }
    public func deleteSharedRule(householdId: String, id: String, revision: Int) async throws {
        try await call { try await client.deleteSharedRule(householdId: householdId, id: id, revision: revision) }
    }
}

/// The person's local offset for `timezoneOffsetMinutes` on create, join and expenses.
public enum LocalTimeZone {
    public static func offsetMinutes(_ zone: TimeZone = .current, at date: Date = Date()) -> Int {
        SettlementCalendar.timezoneOffsetMinutes(secondsFromGMT: zone.secondsFromGMT(for: date))
    }
}

/// Ends the session on a 401 from a shared-data request (MAZ-75).
enum SessionExpiry {
    static func run<Value>(
        _ expired: (@MainActor @Sendable () -> Void)?, _ request: () async throws -> Value
    ) async throws -> Value {
        do {
            return try await request()
        } catch let error as APIError where error.requiresSignIn {
            if let expired { await expired() }
            throw error
        }
    }
}
