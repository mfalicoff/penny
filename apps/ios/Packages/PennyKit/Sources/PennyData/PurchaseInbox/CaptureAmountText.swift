public import Foundation
import PennyDomain

/// The amount the Apple Pay automation hands Capture purchase, read from its text (MAZ-291).
///
/// Shortcuts › Automation › Transaction gives the Transaction's Amount as a Currency value, and
/// Shortcuts turns it into text with the iPhone's language and region when it fills a text
/// parameter. The same purchase reads "$12.34" in en-CA, "12,34 $" in fr-CA, "CA$12.34" in en-US,
/// "12,34 $CA" in fr-FR and "12,34 CA$" in de-DE, with no-break or narrow no-break spaces, a
/// Unicode minus, or parentheses for a refund. Apple doesn't document the text, so Penny reads
/// every form here instead of trusting one, and Settings › Shortcuts shows the text it couldn't
/// read (`CaptureInput`).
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

    /// The letters written next to "$" for a country's dollar, before it ("CA$", "C$", "US$") or
    /// after it ("$CA", "$ CA", "$ US", as French writes them). A three-letter ISO code ("CAD$",
    /// "$ CAD") works too.
    static let dollarMarks: [String: String] = [
        "CA": "CAD", "C": "CAD", "CAN": "CAD", "US": "USD", "U": "USD", "AU": "AUD", "A": "AUD", "NZ": "NZD",
        "HK": "HKD", "MX": "MXN", "NT": "TWD", "S": "SGD", "SG": "SGD", "R": "BRL", "BR": "BRL",
    ]

    /// Other symbols, longest first. Nil: shared by several currencies, resolved with the
    /// preferred ones (`ambiguous`).
    static let symbols: [(symbol: String, code: String?)] = [
        ("zł", "PLN"), ("Kč", "CZK"), ("Ft", "HUF"), ("kr", nil), ("€", "EUR"), ("£", "GBP"), ("₹", "INR"),
        ("₩", "KRW"), ("₪", "ILS"), ("₺", "TRY"), ("₱", "PHP"), ("฿", "THB"), ("₫", "VND"), ("₴", "UAH"),
        ("₦", "NGN"), ("¥", nil), ("$", nil),
    ]

    static let ambiguous: [String: (family: Set<String>, fallback: String)] = [
        "$": (dollars, "USD"),
        "¥": (["JPY", "CNY"], "JPY"),
        "kr": (["SEK", "NOK", "DKK", "ISK"], "SEK"),
    ]

    /// The languages Shortcuts may write the amount in, after the iPhone's own: the ones Penny's
    /// people use (Canada in both languages, the US, France, Germany).
    static let locales: [Locale] = ["en_CA", "fr_CA", "en_US", "fr_FR", "de_DE"].map(Locale.init(identifier:))

    /// The amount and currency in `raw`, or nil when it isn't an amount. `preferred` are the
    /// currencies to read a bare number or a shared symbol ("$", "¥", "kr") as, best first: the
    /// ledger's currency, then the region's. `locale` is the iPhone's, tried first.
    ///
    /// The text may also be a whole sentence: a notification's body, which the iOS 27 "When I
    /// receive a notification" automation passes ("You spent $12.34 with your credit card.").
    /// Penny then reads the first amount written with a currency, else the first number.
    public static func parse(_ raw: String, preferred: [String], locale: Locale = .current) -> Parsed? {
        let preferred = preferred.map { $0.uppercased() }.filter(Currencies.isCurrency)
        let normalized = normalize(raw)
        guard !normalized.isEmpty else { return nil }
        let locales = [locale] + locales
        if let whole = read(normalized, preferred: preferred, locales: locales) { return whole.parsed }
        return search(normalized, preferred: preferred, locales: locales)
    }

    /// The numbers in a sentence: digits grouped by threes, with or without decimals.
    private static let numberPattern = try? NSRegularExpression(
        pattern: #"\d{1,3}(?:[ .,'’]\d{3})+(?:[.,]\d+)?|\d+(?:[.,]\d+)?"#)

    /// The first amount in a sentence. Each number is read with up to seven characters on either
    /// side that hold no digit and don't cut a word ("$", "CA$", " $ CA", "-", "(", " €"). A
    /// currency written right against the number ("$12.34", "12,34€") beats one after a space,
    /// which beats none, so "Visa 4412 $12.34" reads $12.34. Ties go to the first number, and
    /// for one number to the widest reading ("12,34 $ CA" over "12,34 $").
    private static func search(_ text: String, preferred: [String], locales: [Locale]) -> Parsed? {
        guard let numberPattern else { return nil }
        let characters = Array(text)
        let reach = 7
        var best: (score: Int, parsed: Parsed)?
        for match in numberPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let end = text.distance(from: text.startIndex, to: range.upperBound)
            var found: (score: Int, parsed: Parsed)?
            for left in 0...min(reach, start) {
                let from = start - left
                guard left == 0 || isEdge(characters, from: from, to: start, before: from - 1) else { continue }
                for right in 0...min(reach, characters.count - end) {
                    let to = end + right
                    guard right == 0 || isEdge(characters, from: end, to: to, before: to) else { continue }
                    guard let reading = read(String(characters[from..<to]), preferred: preferred, locales: locales)
                    else { continue }
                    let attached =
                        (left > 0 && isMark(characters[start - 1])) || (right > 0 && isMark(characters[end]))
                    let score = reading.marked ? (attached ? 2 : 1) : 0
                    if score >= (found?.score ?? 0) { found = (score, reading.parsed) }
                }
            }
            if let found, found.score > (best?.score ?? -1) { best = found }
            if best?.score == 2 { break }
        }
        return best?.parsed
    }

    /// `characters[from..<to]` has no digit, and the character at `before` (outside it) isn't a
    /// letter, so the extension doesn't start or end inside a word.
    private static func isEdge(_ characters: [Character], from: Int, to: Int, before: Int) -> Bool {
        guard !characters[from..<to].contains(where: \.isNumber) else { return false }
        return !characters.indices.contains(before) || !characters[before].isLetter
    }

    /// A character that can be part of a currency marker, not a space or sign.
    private static func isMark(_ character: Character) -> Bool {
        !" -+()".contains(character)
    }

    /// `text` read as nothing but an amount; `marked` when it names its currency.
    private static func read(_ normalized: String, preferred: [String], locales: [Locale])
        -> (parsed: Parsed, marked: Bool)?
    {
        var text = normalized
        var currency = takeDollarMark(from: &text) ?? takeISOCode(from: &text)
        var marked = currency != nil
        if let match = symbols.first(where: { text.contains($0.symbol) }) {
            marked = true
            if currency == nil {
                if let code = match.code {
                    currency = code
                } else if let rule = ambiguous[match.symbol] {
                    currency = preferred.first(where: rule.family.contains) ?? rule.fallback
                }
            }
            // French writes a symbol shared abroad with its country's letters: "12,34 £GB".
            let country = try? NSRegularExpression(
                pattern: NSRegularExpression.escapedPattern(for: match.symbol) + "[A-Z]{2}(?![A-Za-z])")
            if let country {
                text = country.stringByReplacingMatches(
                    in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
            }
            text = text.replacingOccurrences(of: match.symbol, with: " ")
        }
        let code = currency ?? preferred.first ?? "USD"
        guard Currencies.isCurrency(code) else { return nil }

        // What's left is the number: digits, marks, spaces and a sign.
        var negative = false
        var number = ""
        for character in text {
            switch character {
            case "0"..."9", ".", ",": number.append(character)
            case "-", "(", ")": negative = true
            case " ", "'", "’", "+": continue
            default: return nil
            }
        }
        guard number.contains(where: \.isNumber) else { return nil }
        if let exact = formatted(normalized, currency: code, locales: locales) {
            return (Parsed(amount: exact, currency: code), marked)
        }
        guard let decimal = decimal(number, currency: code) else { return nil }
        return (Parsed(amount: negative ? -decimal : decimal, currency: code), marked)
    }

    /// The text with every Unicode space as " ", every minus or dash as "-", other digits as
    /// ASCII ones, and invisible marks (direction, zero width) dropped.
    static func normalize(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            let properties = scalar.properties
            switch scalar.value {
            case 0x2212, 0x2010...0x2015, 0xFE58, 0xFE63, 0xFF0D:
                scalars.append("-")
            case 0xFF04, 0xFE69:
                scalars.append("$")
            case 0x066B, 0xFF0E:
                scalars.append(".")
            case 0x066C, 0xFF0C:
                scalars.append(",")
            case _ where properties.generalCategory == .format:
                continue
            case _ where properties.isWhitespace:
                scalars.append(" ")
            case _ where properties.numericType == .decimal && !scalar.isASCII:
                guard let value = properties.numericValue, let digit = Unicode.Scalar(48 + UInt32(value)) else {
                    scalars.append(scalar)
                    continue
                }
                scalars.append(digit)
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars).split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    /// A dollar with its country's letters ("CA$", "$CA", "$ US", "CAD$"), removed from `text`.
    private static func takeDollarMark(from text: inout String) -> String? {
        let patterns = [#"(?<![A-Za-z])([A-Za-z]{1,3}) ?\$"#, #"\$ ?([A-Za-z]{1,3})(?![A-Za-z])"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let lettersRange = Range(match.range(at: 1), in: text),
                    let whole = Range(match.range, in: text)
                else { continue }
                let letters = text[lettersRange].uppercased()
                let code =
                    dollarMarks[letters] ?? (letters.count == 3 && Currencies.isCurrency(letters) ? letters : nil)
                guard let code else { continue }
                text.replaceSubrange(whole, with: " ")
                return code
            }
        }
        return nil
    }

    /// The first three-letter word that is a known currency code ("ARS", "eur"), removed.
    private static func takeISOCode(from text: inout String) -> String? {
        var index = text.startIndex
        while index < text.endIndex {
            guard text[index].isLetter else {
                index = text.index(after: index)
                continue
            }
            var end = index
            while end < text.endIndex, text[end].isLetter { end = text.index(after: end) }
            let word = String(text[index..<end]).uppercased()
            if word.count == 3, word.allSatisfy(\.isASCII), Currencies.isCurrency(word) {
                text.replaceSubrange(index..<end, with: " ")
                return word
            }
            index = end
        }
        return nil
    }

    /// The amount when `text` is exactly how one of `locales` writes it in `currency`: parsed by
    /// the system's currency format, then formatted back to the same text. A loose parse could
    /// read "1.234,56" as 1.234 in English, so only an exact round trip counts.
    private static func formatted(_ text: String, currency: String, locales: [Locale]) -> Decimal? {
        for locale in locales {
            let style = Decimal.FormatStyle.Currency(code: currency, locale: locale)
            guard let value = try? Decimal(text, format: style) else { continue }
            if normalize(value.formatted(style)) == text { return value }
        }
        return nil
    }

    /// Digits with "." and "," in either role: with both, the last one is the decimal mark; one
    /// mark used more than once groups thousands; used once before exactly three digits it groups
    /// thousands too, unless the currency has three decimals.
    private static func decimal(_ number: String, currency: String) -> Decimal? {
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

/// What the automation handed Capture purchase for the amount, kept with a refusal so Settings ›
/// Shortcuts can show it (MAZ-291): the text, and the currency value when Shortcuts filled it.
/// Only on this device; never logged or sent.
public struct CaptureInput: Codable, Equatable, Sendable {
    /// Nil when the automation left the text empty.
    public var text: String?
    public var value: Decimal?
    public var valueCurrency: String?

    public init(text: String?, value: Decimal? = nil, valueCurrency: String? = nil) {
        self.text = text
        self.value = value
        self.valueCurrency = valueCurrency
    }

    /// «12,34 $», with invisible characters spelled out (‹U+200E›) and no-break spaces marked
    /// (‹U+00A0›), so the owner can tell us the exact text.
    public var description: String {
        var parts: [String] = []
        if let text {
            var shown = ""
            for scalar in text.unicodeScalars {
                if scalar == " "
                    || (!scalar.properties.isWhitespace && scalar.properties.generalCategory != .format
                        && scalar.properties.generalCategory != .control)
                {
                    shown.unicodeScalars.append(scalar)
                } else {
                    shown += "‹U+\(String(format: "%04X", scalar.value))›"
                }
            }
            parts.append("«\(shown)»")
        } else {
            parts.append("no text")
        }
        if let value {
            parts.append("currency \(value) \(valueCurrency ?? "?")")
        }
        return parts.joined(separator: ", ")
    }
}

/// What a capture did, for the log and Settings › Shortcuts.
public enum CaptureReport: Equatable, Sendable {
    /// Kept on this device for the Inbox (or the same tap was already kept).
    case saved
    /// `received`: what the automation gave for the amount, when the amount was the problem.
    case refused(ShortcutRefusal, received: CaptureInput? = nil)
}

/// A capture that saved nothing, as Settings › Shortcuts shows it.
public struct CaptureProblem: Codable, Equatable, Sendable {
    public var at: Date
    /// The refusal's words ("Sign in to Penny to add expenses. Nothing was added.").
    public var message: String
    /// What the automation gave for the amount when Penny couldn't use it ("Received: «12,34 $»").
    /// Only the newest `CaptureProblemLog.receivedLimit` problems keep it.
    public var received: CaptureInput?

    public init(at: Date, message: String, received: CaptureInput? = nil) {
        self.at = at
        self.message = message
        self.received = received
    }
}

/// The captures that saved nothing on this device (MAZ-291). Capture purchase is silent while
/// paying, so a refusal is kept here and Settings › Shortcuts shows the ones since the last
/// capture Penny kept. It keeps the time and the refusal's words, never the merchant or card. When
/// the amount was the problem, the newest three also keep the text the automation gave, so the
/// owner can tell us what Shortcuts sent. That text stays on the device: it's never logged or sent
/// to telemetry. The log is device-wide (a refusal while signed out has no account) and lives in
/// the app's own defaults.
public struct CaptureProblemLog: Sendable {
    private let suiteName: String?
    private let enabled: Bool
    static let key = "penny.shortcuts.captureProblems.v1"
    static let limit = 5
    /// How many problems keep what the automation gave for the amount.
    static let receivedLimit = 3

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
        case .refused(let refusal, let received):
            record(&state, CaptureProblem(at: date, message: refusal.dialog, received: received))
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
        var withReceived = 0
        for index in state.problems.indices where state.problems[index].received != nil {
            withReceived += 1
            if withReceived > Self.receivedLimit { state.problems[index].received = nil }
        }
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
