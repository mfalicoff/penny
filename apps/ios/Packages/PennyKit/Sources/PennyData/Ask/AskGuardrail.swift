public import Foundation
import PennyDomain

/// Ask Penny's guardrail for open-ended answers (MAZ-298, non-negotiable): before any of the
/// model's text is shown, every amount and percentage in it must equal a value one of Penny's
/// tools returned in this question (`AskEvidence`), after rounding to the precision the text
/// writes ("$1,883" is $1,883.35; "9%" is 8.69%). A sentence with a figure that doesn't check is
/// never shown as written. Numbers inside dates ("Nov 1–9", "Wednesday, Nov 4", "2026"), times
/// and ordinals aren't amounts and are left alone; small bare counts (up to 12) are too.
public struct AskGuardrail: Sendable {
    /// One number the text writes.
    public struct Figure: Hashable, Sendable {
        public enum Kind: Hashable, Sendable {
            /// In one of `currencies` (the home currency when the text names none).
            case money(currencies: Set<String>)
            case percent
            /// A bare number: an amount in the home currency or a count.
            case number
        }

        /// As written, with its sign, currency and percent sign ("+$150.65", "9%").
        public let text: String
        public let kind: Kind
        /// The magnitude, in major units for money.
        public let value: Decimal
        /// The digits written after the decimal separator.
        public let decimals: Int
        /// 1, or 1,000 for "1.9k".
        public let multiplier: Decimal
    }

    /// What the guardrail found in one sentence.
    public struct Result: Hashable, Sendable {
        /// The figures that matched a tool result, as written (Penny draws them in bold).
        public let confirmed: [String]
        /// The figures that didn't: the sentence can't be shown as written.
        public let unconfirmed: [String]
        /// The figures (`AskFigure.id`) the confirmed numbers came from, in the order written.
        public let figureIDs: [String]

        public var isConfirmed: Bool { unconfirmed.isEmpty }
    }

    public let evidence: [AskEvidence]
    /// The home currency: a number without a currency is in it.
    public let currency: String
    public let locale: Locale

    /// What each figure is about (`AskFigure.subject`), so a number several figures gave goes to
    /// the one the sentence names ("$40.00" is the Gym, not Utilities, in "Gym $40.00").
    public let subjects: [String: String]

    public init(evidence: [AskEvidence], currency: String, locale: Locale, subjects: [String: String] = [:]) {
        self.evidence = evidence
        self.currency = currency
        self.locale = locale
        self.subjects = subjects
    }

    // MARK: Checking

    /// Checks every amount and percentage in `text` against the evidence.
    public func check(_ text: String) -> Result {
        var confirmed: [String] = []
        var unconfirmed: [String] = []
        var figures: [String] = []
        for figure in Self.figures(in: text, locale: locale, currency: currency) {
            if let match = matches(figure) {
                confirmed.append(figure.text)
                let named = match.first { id in
                    subjects[id].map { text.range(of: $0, options: .caseInsensitive) != nil } == true
                }
                if let id = named ?? match.first, !figures.contains(id) { figures.append(id) }
            } else {
                unconfirmed.append(figure.text)
            }
        }
        return Result(confirmed: confirmed, unconfirmed: unconfirmed, figureIDs: figures)
    }

    /// The figures the evidence that matches `figure` belongs to, in the order they were
    /// registered (possibly none), or nil when no evidence matches.
    func matches(_ figure: Figure) -> [String]? {
        let tolerance = Self.half(figure.decimals) * figure.multiplier
        let written = figure.value * figure.multiplier
        var matched = false
        var ids: [String] = []
        func found(_ item: AskEvidence) {
            matched = true
            if let id = item.figureID, !ids.contains(id) { ids.append(id) }
        }
        for item in evidence {
            switch (figure.kind, item.value) {
            case (.money(let currencies), .money(let minor, let code)):
                guard currencies.contains(code) else { continue }
                if Self.close(written, Self.major(minor, code), tolerance) { found(item) }
            case (.percent, .percent(let percent)):
                if Self.close(written, Decimal(abs(percent)), tolerance) { found(item) }
            case (.number, .money(let minor, let code)):
                guard code == currency else { continue }
                if Self.close(written, Self.major(minor, code), tolerance) { found(item) }
            case (.number, .count(let count)):
                if figure.decimals == 0, written == Decimal(count) { found(item) }
            default:
                continue
            }
        }
        return matched ? ids : nil
    }

    static func close(_ lhs: Decimal, _ rhs: Decimal, _ tolerance: Decimal) -> Bool {
        let difference = lhs - rhs
        return (difference < 0 ? -difference : difference) <= tolerance
    }

    /// Half a unit of the last digit written: 0.005 for "1.23", 0.5 for "9".
    static func half(_ decimals: Int) -> Decimal {
        var value = Decimal(5)
        for _ in 0...decimals { value /= 10 }
        return value + Decimal(sign: .plus, exponent: -9, significand: 1)
    }

    static func major(_ minor: Int64, _ code: String) -> Decimal {
        var value = Decimal(minor.magnitude)
        for _ in 0..<Self.minorUnits(code) { value /= 10 }
        return value
    }

    static func minorUnits(_ code: String) -> Int { Currency(rawValue: code)?.minorUnits ?? 2 }

    // MARK: Reading numbers

    static let separators: Set<Character> = [",", ".", " ", "\u{00A0}", "\u{202F}", "'", "’"]
    static let signs: Set<Character> = ["-", "−", "+", "–"]
    static let percentSigns: Set<Character> = ["%", "％"]

    /// The numbers in `text` that are amounts, percentages or other figures, leaving out the
    /// numbers of dates, times and ordinals.
    public static func figures(in text: String, locale: Locale, currency: String) -> [Figure] {
        let characters = Array(text)
        let months = monthNames(locale)
        var result: [Figure] = []
        var index = 0
        /// Whether the previous number was part of a date, for ranges ("Nov 1–9", "2026-11-09").
        var previousWasDate = false
        var previousEnd = -10
        while index < characters.count {
            guard characters[index].isASCII, characters[index].isNumber else {
                index += 1
                continue
            }
            let start = index
            var end = index
            var digitsSinceSeparator = 0
            while end < characters.count {
                let character = characters[end]
                if character.isASCII, character.isNumber {
                    digitsSinceSeparator += 1
                    end += 1
                } else if separators.contains(character), end + 1 < characters.count,
                    characters[end + 1].isASCII, characters[end + 1].isNumber
                {
                    // A space groups only before exactly three digits ("1 450,00").
                    if character == " " || character == "\u{00A0}" || character == "\u{202F}" {
                        let group = characters[(end + 1)...].prefix { $0.isASCII && $0.isNumber }.count
                        guard group == 3, digitsSinceSeparator <= 3 else { break }
                    }
                    digitsSinceSeparator = 0
                    end += 1
                } else {
                    break
                }
            }
            let run = String(characters[start..<end])
            defer { index = end }
            // What's around it.
            let before = String(characters[max(0, start - 12)..<start])
            let after = String(characters[end..<min(characters.count, end + 12)])
            let rangeFollows =
                start - previousEnd <= 2 && start > 0
                && (characters[start - 1] == "–" || characters[start - 1] == "-" || characters[start - 1] == "—")
            let isDate =
                (rangeFollows && previousWasDate) || precededByMonth(before, months) || followedByMonth(after, months)
                || isYear(run, before: before, after: after) || isTime(characters, start: start, end: end)
                || isOrdinal(after)
            previousEnd = end
            previousWasDate = isDate
            if isDate { continue }
            // A number inside a word ("B2B", "x2") isn't a figure.
            if start > 0, characters[start - 1].isLetter, currencyBefore(before, locale: locale) == nil { continue }
            guard let parsed = parse(run, locale: locale) else { continue }
            let prefix = currencyBefore(before, locale: locale)
            let suffixCurrency = currencyAfter(after, locale: locale)
            let percent = isPercent(after)
            let multiplier = multiplierAfter(after)
            if let letter = after.first, letter.isLetter, multiplier == 1, suffixCurrency == nil, !percent {
                // "4th", "3x", "12pm": not a figure.
                continue
            }
            var textStart = start - (prefix?.length ?? 0)
            if textStart > 0, signs.contains(characters[textStart - 1]), characters[textStart - 1] != "–" {
                textStart -= 1
            }
            var textEnd = end
            if percent { textEnd += after.prefix { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }.count + 1 }
            if let suffixCurrency { textEnd += suffixCurrency.length }
            if multiplier != 1 { textEnd += 1 }
            let written = String(characters[textStart..<min(characters.count, textEnd)])
            let kind: Figure.Kind
            if percent {
                kind = .percent
            } else if let codes = prefix?.codes ?? suffixCurrency?.codes {
                kind = .money(currencies: codes)
            } else if parsed.decimals > 0 && parsed.decimals == minorUnits(currency) {
                kind = .money(currencies: [currency])
            } else {
                // Small bare counts ("3 things", "2 trips") aren't amounts.
                if parsed.decimals == 0, !parsed.grouped, parsed.value <= 12 { continue }
                kind = .number
            }
            result.append(
                Figure(
                    text: written, kind: kind, value: parsed.value, decimals: parsed.decimals,
                    multiplier: multiplier))
        }
        return result
    }

    struct Parsed {
        let value: Decimal
        let decimals: Int
        let grouped: Bool
    }

    /// Reads "1,883.35", "1 883,35", "1.883,35", "1'883.35", "65" with the locale's separators.
    static func parse(_ run: String, locale: Locale) -> Parsed? {
        let marks = run.filter { separators.contains($0) }
        var decimalMark: Character?
        let points = marks.filter { $0 == "." || $0 == "," }
        if Set(points).count == 2 {
            decimalMark = points.last
        } else if let mark = points.first, points.count == 1 {
            let digitsAfter = run.split(separator: mark, omittingEmptySubsequences: false).last?.count ?? 0
            // One mark before exactly three digits groups ("1,883"); otherwise it's the decimal ("8.7").
            if digitsAfter != 3 { decimalMark = mark }
        }
        var digits = ""
        var decimals = 0
        var seenDecimal = false
        for character in run {
            if character == decimalMark {
                digits.append(".")
                seenDecimal = true
            } else if character.isNumber {
                digits.append(character)
                if seenDecimal { decimals += 1 }
            }
        }
        guard let value = Decimal(string: digits, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let grouped = marks.contains { $0 != decimalMark }
        return Parsed(value: value, decimals: decimals, grouped: grouped)
    }

    // MARK: Context

    struct Marker {
        let codes: Set<String>
        /// Characters it takes in the text, with the space between it and the number.
        let length: Int
    }

    /// Currency signs and the codes they can mean. "$" is any dollar; "CA$", "C$" and "CAD" are
    /// Canadian dollars only.
    static let symbols: [(String, Set<String>)] = [
        ("CA$", ["CAD"]), ("C$", ["CAD"]), ("US$", ["USD"]), ("A$", ["AUD"]), ("AU$", ["AUD"]), ("NZ$", ["NZD"]),
        ("HK$", ["HKD"]), ("S$", ["SGD"]), ("MX$", ["MXN"]), ("R$", ["BRL"]), ("NT$", ["TWD"]),
        ("$", ["CAD", "USD", "AUD", "NZD", "HKD", "SGD", "MXN", "TWD", "ARS", "CLP", "COP"]),
        ("€", ["EUR"]), ("£", ["GBP"]), ("¥", ["JPY", "CNY"]), ("JP¥", ["JPY"]), ("CN¥", ["CNY"]), ("₹", ["INR"]),
        ("₩", ["KRW"]), ("₪", ["ILS"]), ("₺", ["TRY"]), ("₫", ["VND"]), ("₱", ["PHP"]), ("฿", ["THB"]),
        ("₴", ["UAH"]), ("₽", ["RUB"]), ("zł", ["PLN"]), ("Fr.", ["CHF"]), ("kr", ["SEK", "NOK", "DKK", "ISK"]),
    ]

    /// The currency written just before a number ("$", "CA$ ", "CAD ", "-$"), if any.
    static func currencyBefore(_ before: String, locale: Locale) -> Marker? {
        var text = Substring(before)
        var length = 0
        // "$-5" and "$ 5".
        if let last = text.last, signs.contains(last) {
            text = text.dropLast()
            length += 1
        }
        if let last = text.last, last == " " || last == "\u{00A0}" || last == "\u{202F}" {
            text = text.dropLast()
            length += 1
        }
        // The longer signs come first in `symbols`, so "CA$" is never read as "A$" or "$".
        for (symbol, codes) in symbols where text.hasSuffix(symbol) {
            if symbol.first?.isLetter == true, text.dropLast(symbol.count).last?.isLetter == true { continue }
            return Marker(codes: codes, length: length + symbol.count)
        }
        if let code = isoCode(text.suffix(3)), !text.dropLast(3).last.map(\.isLetter).isTrue {
            return Marker(codes: [code], length: length + 3)
        }
        return nil
    }

    /// The currency written just after a number ("12,50 €", "100 CAD", "50 kr").
    static func currencyAfter(_ after: String, locale: Locale) -> Marker? {
        let spaces = after.prefix { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }.count
        guard spaces <= 1 else { return nil }
        let text = after.dropFirst(spaces)
        for (symbol, codes) in symbols where text.hasPrefix(symbol) {
            let next = text.dropFirst(symbol.count).first
            if symbol.last?.isLetter == true, next?.isLetter == true { continue }
            return Marker(codes: codes, length: spaces + symbol.count)
        }
        if let code = isoCode(text.prefix(3)), !text.dropFirst(3).first.map(\.isLetter).isTrue {
            return Marker(codes: [code], length: spaces + 3)
        }
        return nil
    }

    static func isoCode(_ text: Substring) -> String? {
        guard text.count == 3, text.allSatisfy({ $0.isASCII && $0.isUppercase }) else { return nil }
        let code = String(text)
        return Locale.commonISOCurrencyCodes.contains(code) ? code : nil
    }

    static func isPercent(_ after: String) -> Bool {
        let text = after.drop { $0 == " " || $0 == "\u{00A0}" || $0 == "\u{202F}" }
        guard after.count - text.count <= 1 else { return false }
        if let first = text.first, percentSigns.contains(first) { return true }
        let lower = text.lowercased()
        return lower.hasPrefix("percent") || lower.hasPrefix("per cent")
    }

    static func multiplierAfter(_ after: String) -> Decimal {
        guard let first = after.first, first == "k" || first == "K" else { return 1 }
        let next = after.dropFirst().first
        return next.map { $0.isLetter } == true ? 1 : 1000
    }

    /// "Nov 4", "November 9", "Wednesday, Nov 4", "le 4".
    static func precededByMonth(_ before: String, _ months: Set<String>) -> Bool {
        let words = before.split { !$0.isLetter && $0 != "." }.map { $0.lowercased().trimmingCharacters(in: ["."]) }
        guard let last = words.last else { return false }
        // The month must touch the number: "Nov 4", not "Groceries in November, 158.77".
        let tail = before.reversed().prefix { !$0.isLetter }
        guard tail.allSatisfy({ $0 == " " || $0 == "\u{00A0}" || $0 == "." }), tail.count <= 2 else { return false }
        return months.contains(last)
    }

    /// "4 November", "9 nov.".
    static func followedByMonth(_ after: String, _ months: Set<String>) -> Bool {
        guard after.first == " " || after.first == "\u{00A0}" else { return false }
        let word = after.dropFirst().prefix { $0.isLetter }.lowercased()
        return months.contains(word)
    }

    /// A bare year: four digits from 1900 to 2100 without a currency or a percent sign.
    static func isYear(_ run: String, before: String, after: String) -> Bool {
        guard run.count == 4, run.allSatisfy(\.isNumber), let year = Int(run), (1900...2100).contains(year)
        else { return false }
        return !isPercent(after)
            && symbols.allSatisfy { !before.trimmingCharacters(in: .whitespaces).hasSuffix($0.0) }
    }

    /// "9:41".
    static func isTime(_ characters: [Character], start: Int, end: Int) -> Bool {
        (start > 0 && characters[start - 1] == ":")
            || (end < characters.count && characters[end] == ":")
                && end + 1 < characters.count && characters[end + 1].isNumber
    }

    /// "4th", "1st", "2nd", "3rd", "4e".
    static func isOrdinal(_ after: String) -> Bool {
        let suffix = after.prefix { $0.isLetter }.lowercased()
        return ["st", "nd", "rd", "th", "e", "er", "re"].contains(suffix)
    }

    /// Month names and short names in English and the locale's language.
    static func monthNames(_ locale: Locale) -> Set<String> {
        var names = Set<String>()
        for identifier in [locale.identifier, "en_US_POSIX"] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.locale = Locale(identifier: identifier)
            for list in [
                calendar.monthSymbols, calendar.shortMonthSymbols, calendar.standaloneMonthSymbols,
                calendar.shortStandaloneMonthSymbols,
            ] {
                for name in list { names.insert(name.lowercased().trimmingCharacters(in: ["."])) }
            }
        }
        names.insert("sept")
        return names
    }
}

extension Optional where Wrapped == Bool {
    fileprivate var isTrue: Bool { self == true }
}
