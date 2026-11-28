public import Foundation
public import SwiftUI

/// What an amount means, which decides its sign and color (design-kit `Money`): expenses use
/// the label color with a minus sign, never red; income is green with a plus sign;
/// investments are indigo and unsigned; pending (expected or waiting) is amber.
nonisolated public enum MoneyMeaning: Sendable {
    case expense, income, investment, pending, neutral
}

/// Formats integer cents. Pure, so the rules are tested without a view.
nonisolated public enum MoneyFormat {
    /// The typographic minus the design uses (U+2212), not a hyphen.
    public static let minus = "\u{2212}"

    /// The ISO 4217 currencies whose minor unit isn't a hundredth (MAZ-151 phase 2: a household or
    /// shared trip may use any currency). Kept equal to `Currencies.all` by `CurrencyTextTests`.
    public static let minorUnitExceptions: [String: Int] = [
        "BIF": 0, "CLP": 0, "DJF": 0, "GNF": 0, "ISK": 0, "JPY": 0, "KMF": 0, "KRW": 0, "PYG": 0, "RWF": 0,
        "UGX": 0, "VND": 0, "VUV": 0, "XAF": 0, "XOF": 0, "XPF": 0,
        "BHD": 3, "IQD": 3, "JOD": 3, "KWD": 3, "LYD": 3, "OMR": 3, "TND": 3,
    ]

    /// Decimal places of `currency`'s minor unit: 2 unless it is an exception.
    public static func minorUnits(_ currency: String) -> Int { minorUnitExceptions[currency] ?? 2 }

    /// Minor units in one unit of `currency`: 100, 1 for yen, 1000 for dinars (contract 2.7.0: any
    /// home currency, so never assume a hundredth).
    public static func scale(_ currency: String) -> Int64 {
        var scale: Int64 = 1
        for _ in 0..<minorUnits(currency) { scale *= 10 }
        return scale
    }

    private static func value(_ cents: Int64, currency: String) -> Decimal {
        var scale = Decimal(1)
        for _ in 0..<minorUnits(currency) { scale *= 10 }
        return Decimal(cents.magnitude) / scale
    }

    /// `cents` (minor units) in `currency` (ISO code), without a sign: "$48.90", "¥13,700".
    public static func amount(_ cents: Int64, currency: String, locale: Locale = .current) -> String {
        value(cents, currency: currency).formatted(
            .currency(code: currency).locale(locale).precision(.fractionLength(minorUnits(currency))))
    }

    /// `cents` rounded to whole units, without a sign: "$1,883" (the cards' compact legends and
    /// the empty Home's "$0"). Use it only where the exact amount is a tap away or zero.
    public static func whole(_ cents: Int64, currency: String, locale: Locale = .current) -> String {
        value(cents, currency: currency).formatted(
            .currency(code: currency).locale(locale).precision(.fractionLength(0)).rounded(
                rule: .toNearestOrAwayFromZero))
    }

    /// A signed total rounded to whole units: "−$1,117", "$1,117" (Home's Left to spend with
    /// Show cents on Home off, MAZ-250). An amount that rounds to zero has no minus.
    public static func signedWhole(_ cents: Int64, currency: String, locale: Locale = .current) -> String {
        let text = whole(cents, currency: currency, locale: locale)
        return cents < 0 && cents.magnitude * 2 >= UInt64(scale(currency)) ? minus + text : text
    }

    /// The amount with the sign its meaning takes: "−$48.90", "+$3,200.00", "$200.00".
    /// A negative `cents` with `.neutral` (a signed total such as Left to spend) keeps its minus.
    public static func signed(
        _ cents: Int64, meaning: MoneyMeaning, currency: String, locale: Locale = .current
    ) -> String {
        let text = amount(cents, currency: currency, locale: locale)
        switch meaning {
        case .expense: return cents == 0 ? text : minus + text
        case .income: return cents == 0 ? text : "+" + text
        case .investment, .pending: return text
        case .neutral: return cents < 0 ? minus + text : text
        }
    }

    /// What VoiceOver reads: the amount and its meaning in words, never a symbol.
    public static func spoken(
        _ cents: Int64, meaning: MoneyMeaning, currency: String, locale: Locale = .current
    ) -> String {
        let text = amount(cents, currency: currency, locale: locale)
        switch meaning {
        case .expense: return "\(text) spent"
        case .income: return "\(text) received"
        case .investment: return "\(text) invested"
        case .pending: return "\(text) expected"
        case .neutral: return cents < 0 ? "minus \(text)" : text
        }
    }

    /// What the keypad has typed so far ("3200.5", always a dot), grouped and with the decimal
    /// separator of `locale`: "3,200.5" in English, "3 200,5" in French. The fraction stays as
    /// typed, so a trailing separator or one cent digit shows while typing. Anything that isn't
    /// digits with at most one dot (an empty draft included) comes back unchanged.
    public static func typed(_ text: String, locale: Locale = .current) -> String {
        let parts = text.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let isDigits = { (part: Substring) in part.allSatisfy { $0.isASCII && $0.isNumber } }
        guard let whole = parts.first, !whole.isEmpty, isDigits(whole), parts.count == 1 || isDigits(parts[1]),
            let value = Decimal(string: String(whole), locale: Locale(identifier: "en_US_POSIX"))
        else { return text }
        let grouped = value.formatted(.number.locale(locale).grouping(.automatic).precision(.fractionLength(0)))
        guard parts.count == 2 else { return grouped }
        return grouped + (locale.decimalSeparator ?? ".") + parts[1]
    }

    /// Splits "$1,116.65" into "$1,116" and ".65" so the hero can draw the cents smaller.
    public static func heroParts(_ text: String, locale: Locale = .current) -> (whole: String, fraction: String) {
        let separator = locale.decimalSeparator ?? "."
        guard let range = text.range(of: separator, options: .backwards) else { return (text, "") }
        return (String(text[..<range.lowerBound]), String(text[range.lowerBound...]))
    }
}

extension MoneyMeaning {
    public var color: Color {
        switch self {
        case .expense, .neutral: PennyColor.label
        case .income: PennyColor.income
        case .investment: PennyColor.invest
        case .pending: PennyColor.pending
        }
    }
}

/// An amount in a row or a total: tabular digits so columns line up, the meaning's color and
/// sign, and a spoken label.
public struct MoneyText: View {
    private let cents: Int64
    private let meaning: MoneyMeaning
    private let currency: String
    private let style: Font

    public init(_ cents: Int64, meaning: MoneyMeaning, currency: String, style: Font = .body.weight(.semibold)) {
        self.cents = cents
        self.meaning = meaning
        self.currency = currency
        self.style = style
    }

    public var body: some View {
        Text(MoneyFormat.signed(cents, meaning: meaning, currency: currency))
            .font(style.monospacedDigit())
            .foregroundStyle(meaning.color)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .accessibilityLabel(MoneyFormat.spoken(cents, meaning: meaning, currency: currency))
    }
}

/// The one big number that leads a screen (Home's **Left to spend**). The cents are smaller
/// and muted. It scales with Dynamic Type and never truncates; it shrinks to fit instead.
public struct HeroAmount<Detail: View>: View {
    private let label: String
    private let cents: Int64
    private let currency: String
    private let tone: MoneyMeaning
    private let dimmed: Bool
    private let showsCents: Bool
    private let detail: Detail

    /// `dimmed` draws a whole amount in the secondary label color with no cents, for a month
    /// with nothing in it yet (the `empty-home` card's "$0"). `showsCents` false rounds the amount
    /// to whole units (Show cents on Home, MAZ-250); VoiceOver still reads the exact amount.
    public init(
        _ label: String, cents: Int64, currency: String, tone: MoneyMeaning = .neutral, dimmed: Bool = false,
        showsCents: Bool = true, @ViewBuilder detail: () -> Detail
    ) {
        self.label = label
        self.cents = cents
        self.currency = currency
        self.tone = tone
        self.dimmed = dimmed
        self.showsCents = showsCents
        self.detail = detail()
    }

    public var body: some View {
        let text =
            dimmed
            ? MoneyFormat.whole(cents, currency: currency)
            : showsCents
                ? MoneyFormat.signed(cents, meaning: .neutral, currency: currency)
                : MoneyFormat.signedWhole(cents, currency: currency)
        let parts = dimmed || !showsCents ? (whole: text, fraction: "") : MoneyFormat.heroParts(text)
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased())
                .font(PennyFont.style(.footnote))
                .foregroundStyle(PennyColor.secondaryLabel)
            let whole = Text(parts.whole).foregroundStyle(dimmed ? PennyColor.secondaryLabel : tone.color)
            let fraction = Text(parts.fraction).foregroundStyle(PennyColor.secondaryLabel).font(.title.weight(.bold))
            Text("\(whole)\(fraction)")
                .modifier(HeroAmountFont())
                // Counts to a new total digit by digit (MAZ-287); at once under Reduce Motion.
                .pennyCounting(Double(cents))
                .lineLimit(1)
                .minimumScaleFactor(0.4)
            detail
                .font(PennyFont.style(.subhead))
                .foregroundStyle(PennyColor.secondaryLabel)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(MoneyFormat.spoken(cents, meaning: .neutral, currency: currency))")
    }
}

extension HeroAmount where Detail == EmptyView {
    public init(_ label: String, cents: Int64, currency: String, tone: MoneyMeaning = .neutral) {
        self.init(label, cents: cents, currency: currency, tone: tone) { EmptyView() }
    }
}
