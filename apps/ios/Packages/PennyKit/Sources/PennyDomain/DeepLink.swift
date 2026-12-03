public import Foundation

/// A destination reached from a `penny://` URL. Every route in contracts/design-baseline.json
/// `navigation.routes` has one, as do the links widgets, notifications and the OIDC callback
/// open.
/// MAZ-69 maps these onto the shell; this type only decides where a URL points.
public enum DeepLink: Equatable, Sendable {
    case home
    case activity
    /// Activity on an Ask Penny answer's filters (MAZ-298): what Show in Activity in the "Ask Penny"
    /// snippet opens. `penny:///transactions?kind=expense&month=2026-11&category=<id>`; also
    /// `year=YYYY`, `period=all`, `trip`, `account`, `household` and `merchant`. The URL scheme is
    /// unchanged: these are query keys on Activity's existing route.
    case activityFilters(ActivityFilters)
    /// Activity with Ask on, on the suggested questions (MAZ-298): `penny:///transactions?ask=1`.
    case ask
    /// Activity with Ask on, showing a question Siri answered (MAZ-298, open-ended questions): the
    /// Siri snippet's Open in Penny, `penny:///transactions?ask=1&question=…`. The link never
    /// leaves the device.
    case askQuestion(String)
    case addEntry
    /// Quick add (MAZ-291): Add entry as a new expense on the default account, what the Add expense
    /// control opens: `penny:///entries/quick`.
    case quickAdd
    case settings(SettingsPage)
    case households
    case household(id: String)
    case householdExpense(householdID: String, expenseID: String)
    /// A household on a given month, optionally one of that month's expenses (MAZ-79): what a
    /// household notification opens (`HouseholdNotification`), also reached by the notification
    /// route `penny:///households/<id>?month=YYYY-MM&expenseId=<id>`.
    case householdMonth(householdID: String, month: MonthKey, expenseID: String?)
    /// The receipt inbox (MAZ-184), optionally opened on one item: what a "New receipt"
    /// notification opens (`ReceiptInboxNotification`). Not a URL route.
    case receiptInbox(itemID: String?)
    /// A month's recap (MAZ-292): what a "recap is ready" notification opens. Not a URL route, so
    /// the URL scheme and its routes stay as they are.
    case recap(month: MonthKey)
    case trips
    case trip(id: String)
    /// A household invite (MAZ-75): `penny://join?code=<CODE>&server=<server URL>`, from a QR
    /// code or a shared link. The values are kept as sent; `InviteLink(code:server:current:)`
    /// validates them (a malformed link is shown as one, never dropped silently). A query key
    /// that appears twice makes the whole link malformed (both values nil).
    case join(code: String?, server: String?)
    /// The OIDC redirect. Its query (code, state, error) is passed on untouched.
    case authCallback(query: [URLQueryItem])

    public enum SettingsPage: String, Equatable, Sendable, CaseIterable {
        case accounts
        case categories
        case recurring
    }

    /// The URL scheme registered in the app's Info.plist (`CFBundleURLSchemes`), frozen for
    /// TestFlight/App Store continuity.
    public static let scheme = "penny"

    /// Parses a `penny://` URL. Links come in two forms, and both are accepted:
    /// with an empty host (`penny:///entries/new`) and with the first path segment as
    /// the host (`penny://entries/new`, used by the widget). Returns nil for other
    /// schemes and unknown routes, so a caller can fall back to Home without guessing.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        var segments = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if let host = components.host, !host.isEmpty {
            segments.insert(host, at: 0)
        }
        guard let link = Self.route(segments, query: components.queryItems ?? []) else { return nil }
        self = link
    }

    private static func route(_ segments: [String], query: [URLQueryItem]) -> DeepLink? {
        guard segments.allSatisfy(isSafeSegment) else { return nil }
        guard let first = segments.first else { return .home }
        let rest = Array(segments.dropFirst())

        switch (first, rest.count) {
        case ("transactions", 0): return activityLink(query)
        case ("entries", 1) where rest[0] == "new": return .addEntry
        case ("entries", 1) where rest[0] == "quick": return .quickAdd
        case ("households", 0): return .households
        case ("households", 1): return householdLink(rest[0], query)
        case ("households", 3) where rest[1] == "expenses":
            return .householdExpense(householdID: rest[0], expenseID: rest[2])
        case ("trips", 0): return .trips
        case ("trips", 1): return .trip(id: rest[0])
        case ("auth", 1) where rest[0] == "callback": return .authCallback(query: query)
        case ("join", 0): return joinLink(query)
        case (_, 0): return SettingsPage(rawValue: first).map(DeepLink.settings)
        default: return nil
        }
    }

    /// `month` (and `expenseId`) from the notification route. Without a valid month the link
    /// opens the household.
    private static func householdLink(_ id: String, _ query: [URLQueryItem]) -> DeepLink {
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let month = value("month"),
            let notification = HouseholdNotification(householdID: id, month: month, expenseID: value("expenseId"))
        else { return .household(id: id) }
        return notification.deepLink
    }

    private static func joinLink(_ query: [URLQueryItem]) -> DeepLink {
        let names = query.map(\.name)
        guard Set(names).count == names.count else { return .join(code: nil, server: nil) }
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        return .join(code: value("code"), server: value("server"))
    }

    /// Activity, with Ask on or an answer's filters when the query names them.
    private static func activityLink(_ query: [URLQueryItem]) -> DeepLink {
        func value(_ name: String) -> String? {
            query.first { $0.name == name }?.value.flatMap { $0.isEmpty || $0.count > 128 ? nil : $0 }
        }
        if value("ask") == "1" {
            if let question = query.first(where: { $0.name == "question" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty, question.count <= 500
            {
                return .askQuestion(question)
            }
            return .ask
        }
        let period: ActivityFilters.Period? =
            if let month = value("month").flatMap(MonthKey.init) {
                .month(month)
            } else if let year = value("year").flatMap(Int.init), (2000...2100).contains(year) {
                .year(year)
            } else if value("period") == "all" {
                .allTime
            } else {
                nil
            }
        let kind = value("kind").flatMap(EntryKind.init(rawValue:))
        guard
            period != nil || kind != nil
                || ["category", "trip", "account", "household", "merchant"].contains(where: { value($0) != nil })
        else { return .activity }
        return .activityFilters(
            ActivityFilters(
                period: period ?? .allTime, kind: kind, categoryId: value("category"), tripId: value("trip"),
                accountId: value("account"), householdId: value("household"), merchant: value("merchant"),
                through: value("through").flatMap(CalendarDate.init)))
    }

    /// The link that opens Activity on `filters` (the query is left out: it never leaves Ask).
    public static func activityURL(_ filters: ActivityFilters) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = ""
        components.path = "/transactions"
        var items: [URLQueryItem] = []
        switch filters.period {
        case .month(let month): items.append(URLQueryItem(name: "month", value: month.description))
        case .year(let year): items.append(URLQueryItem(name: "year", value: String(year)))
        case .allTime: items.append(URLQueryItem(name: "period", value: "all"))
        }
        let named: [(String, String?)] = [
            ("kind", filters.kind?.rawValue), ("category", filters.categoryId), ("trip", filters.tripId),
            ("account", filters.accountId), ("household", filters.householdId), ("merchant", filters.merchant),
            ("through", filters.through?.description),
        ]
        for (name, value) in named { if let value { items.append(URLQueryItem(name: name, value: value)) } }
        components.queryItems = items
        return components.url
    }

    /// The link that opens Activity with Ask on.
    public static let askURL = URL(string: "penny:///transactions?ask=1")

    /// The link that opens Ask on `question` (Siri's Open in Penny).
    public static func askURL(question: String) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = ""
        components.path = "/transactions"
        components.queryItems = [
            URLQueryItem(name: "ask", value: "1"), URLQueryItem(name: "question", value: question),
        ]
        return components.url
    }

    /// Identifiers are opaque server ids; reject traversal and empty-looking segments
    /// instead of passing them on to a lookup.
    private static func isSafeSegment(_ segment: String) -> Bool {
        segment != "." && segment != ".." && segment.count <= 128
    }
}
