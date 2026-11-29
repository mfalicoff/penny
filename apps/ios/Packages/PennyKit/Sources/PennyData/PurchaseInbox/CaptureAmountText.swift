public import Foundation
import PennyDomain

/// The amount the Apple Pay automation hands Capture purchase, read from its text (MAZ-291).
///
/// Shortcuts › Automation › Transaction gives the Transaction's Amount as text with its currency,
/// formatted for the iPhone's region: "$12.34", "CA$12.34", "12,34 €", "ARS 23,400.00",
/// "1 234,56 kr". A typed currency parameter can't take that text: Shortcuts leaves the parameter
/// empty, and with Run Immediately it can't ask for it, so nothing ran. The intent takes text and
/// Penny reads it here instead.
public enum CaptureAmountText {
    public struct Parsed: Equatable, Sendable {
        /// Negative for a refund ("-$5.00", "($5.00)").
        public var amount: Decimal
        /// An ISO 4217 code Penny knows.
        public var currency: String

        public init(amount: Decimal, currency: String) {
            self.amount = amount
            self.currency = currency
        }
    }

    /// Currencies written with a bare "$".
    static let dollars: Set<String> = [
        "USD", "CAD", "AUD", "NZD", "HKD", "SGD", "MXN", "TWD", "BSD", "BBD", "BMD", "BZD", "BND", "FJD", "GYD",
        "JMD", "KYD", "LRD", "NAD", "SBD", "SRD", "TTD", "XCD", "ARS", "CLP", "COP", "CUP", "DOP", "UYU",
    ]

    /// Symbols, longest first so "CA$" wins over "$". Nil: shared by several currencies, resolved
    /// with the preferred ones (`ambiguous`).
    static let symbols: [(symbol: String, code: String?)] = [
        ("CA$", "CAD"), ("US$", "USD"), ("AU$", "AUD"), ("NZ$", "NZD"), ("HK$", "HKD"), ("MX$", "MXN"),
        ("NT$", "TWD"), ("C$", "CAD"), ("A$", "AUD"), ("S$", "SGD"), ("R$", "BRL"), ("zł", "PLN"), ("Kč", "CZK"),
        ("Ft", "HUF"), ("kr", nil), ("€", "EUR"), ("£", "GBP"), ("₹", "INR"), ("₩", "KRW"), ("₪", "ILS"),
        ("₺", "TRY"), ("₱", "PHP"), ("฿", "THB"), ("₫", "VND"), ("₴", "UAH"), ("₦", "NGN"), ("¥", nil),
        ("$", nil),
    ]

    static let ambiguous: [String: (family: Set<String>, fallback: String)] = [
        "$": (dollars, "USD"),
        "¥": (["JPY", "CNY"], "JPY"),
        "kr": (["SEK", "NOK", "DKK", "ISK"], "SEK"),
    ]

    /// The amount and currency in `raw`, or nil when it isn't an amount. `preferred` are the
    /// currencies to read a bare number or a shared symbol ("$", "¥", "kr") as, best first: the
    /// ledger's currency, then the region's.
    public static func parse(_ raw: String, preferred: [String]) -> Parsed? {
        let preferred = preferred.map { $0.uppercased() }.filter(Currencies.isCurrency)
        var text = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{202F}", with: " ")
            .replacingOccurrences(of: "\u{2009}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        var currency: String?
        if let (code, range) = isoCode(in: text) {
            currency = code
            text.removeSubrange(range)
        }
        if let match = symbols.first(where: { text.contains($0.symbol) }) {
            if currency == nil {
                if let code = match.code {
                    currency = code
                } else if let rule = ambiguous[match.symbol] {
                    currency = preferred.first(where: rule.family.contains) ?? rule.fallback
                }
            }
            if let range = text.range(of: match.symbol) { text.removeSubrange(range) }
        }
        let code = currency ?? preferred.first ?? "USD"
        guard Currencies.isCurrency(code) else { return nil }

        var negative = false
        var number = ""
        for character in text {
            switch character {
            case "0"..."9", ".", ",": number.append(character)
            case "-", "−", "(", ")": negative = true
            case " ", "'", "’", "+": continue
            default: return nil
            }
        }
        guard let decimal = decimal(number, currency: code) else { return nil }
        return Parsed(amount: negative ? -decimal : decimal, currency: code)
    }

    /// The first three-letter word that is a known currency code ("ARS", "eur").
    private static func isoCode(in text: String) -> (String, Range<String.Index>)? {
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isLetter else {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, text[end].isLetter { end = text.index(after: end) }
            let word = String(text[index..<end]).uppercased()
            if word.count == 3, word.allSatisfy(\.isASCII), Currencies.isCurrency(word) { return (word, index..<end) }
            index = end
        }
        return nil
    }

    /// Digits with "." and "," in either role: with both, the last one is the decimal mark; one
    /// mark used more than once groups thousands; used once before exactly three digits it groups
    /// thousands too, unless the currency has three decimals.
    private static func decimal(_ number: String, currency: String) -> Decimal? {
        guard number.contains(where: \.isNumber) else { return nil }
        let marks = number.filter { $0 == "." || $0 == "," }
        var decimalMark: Character?
        if Set(marks).count == 2 {
            decimalMark = marks.last
        } else if let mark = marks.first {
            let after = number.split(separator: mark, omittingEmptySubsequences: false).last ?? ""
            let units = (try? Currencies.minorUnits(currency)) ?? 2
            let grouping = marks.count > 1 || (after.count == 3 && units != 3)
            decimalMark = grouping ? nil : mark
        }
        var plain = ""
        for character in number {
            if character == decimalMark {
                plain.append(".")
            } else if character.isNumber {
                plain.append(character)
            }
        }
        if plain.hasPrefix(".") { plain = "0" + plain }
        if plain.hasSuffix(".") { plain.removeLast() }
        return Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX"))
    }
}

/// What a capture did, for the log and Settings › Shortcuts.
public enum CaptureReport: Equatable, Sendable {
    /// Kept on this device for the Inbox (or the same tap was already kept).
    case saved
    case refused(ShortcutRefusal)
}

/// A capture that saved nothing, as Settings › Shortcuts shows it.
public struct CaptureProblem: Codable, Equatable, Sendable {
    public var at: Date
    /// The refusal's words ("Sign in to Penny to add expenses. Nothing was added.").
    public var message: String

    public init(at: Date, message: String) {
        self.at = at
        self.message = message
    }
}

/// The captures that saved nothing on this device (MAZ-291). Capture purchase is silent while
/// paying, so a refusal is kept here and Settings › Shortcuts shows the ones since the last
/// capture Penny kept. Only the time and the refusal's words: no merchant, amount or card. It's
/// device-wide (a refusal while signed out has no account) and lives in the app's own defaults.
public struct CaptureProblemLog: Sendable {
    private let suiteName: String?
    private let enabled: Bool
    static let key = "penny.shortcuts.captureProblems.v1"
    static let limit = 5

    /// Kept in `suiteName`'s defaults (the app's own when nil).
    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
        enabled = true
    }

    private init(disabled: Void) {
        suiteName = nil
        enabled = false
    }

    /// Keeps nothing (tests and previews).
    public static let none = CaptureProblemLog(disabled: ())

    private struct State: Codable {
        var problems: [CaptureProblem] = []
        var lastSaved: Date?
    }

    private var defaults: UserDefaults? {
        guard enabled else { return nil }
        return suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private func load() -> State {
        guard let data = defaults?.data(forKey: Self.key),
            let state = try? JSONDecoder().decode(State.self, from: data)
        else { return State() }
        return state
    }

    private func save(_ state: State) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        defaults?.set(data, forKey: Self.key)
    }

    public func record(_ report: CaptureReport, at date: Date) {
        guard enabled else { return }
        var state = load()
        switch report {
        case .saved:
            state.lastSaved = max(date, state.lastSaved ?? date)
        case .refused(let refusal):
            record(&state, CaptureProblem(at: date, message: refusal.dialog))
        }
        save(state)
    }

    /// A problem after the capture itself, such as the server refusing it on upload.
    public func record(_ problem: CaptureProblem) {
        guard enabled else { return }
        var state = load()
        record(&state, problem)
        save(state)
    }

    private func record(_ state: inout State, _ problem: CaptureProblem) {
        state.problems.append(problem)
        state.problems.sort { $0.at > $1.at }
        if state.problems.count > Self.limit { state.problems.removeLast(state.problems.count - Self.limit) }
    }

    /// The problems since the last capture Penny kept, newest first.
    public var unresolved: [CaptureProblem] {
        let state = load()
        return state.problems.filter { problem in state.lastSaved.map { problem.at >= $0 } ?? true }
    }

    public func clear() {
        defaults?.removeObject(forKey: Self.key)
    }
}
