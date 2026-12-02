public import PennyData
import PennyDesign
public import PennyDomain
public import SwiftUI

/// The "Ask Penny" result snippet for Siri, Shortcuts and Spotlight (`iphone-ask-siri`,
/// `ipad-ask-siri`, MAZ-298): the total, its scope and a small bar for each of the top categories,
/// the one asked about in full and the others dimmed, then Show in Activity, which the app target
/// passes in as an intent button. The sentence above it is Siri's dialog. Drawn static: the system
/// animates the snippet.
public struct AskSnippet<Actions: View>: View {
    private let answer: AskAnswer
    private let text: AskText
    private let report: LedgerReport
    private let actions: Actions

    public init(answer: AskAnswer, text: AskText, @ViewBuilder actions: () -> Actions) {
        self.answer = answer
        self.text = text
        report = text.ledger.report
        self.actions = actions()
    }

    /// At most four bars: the largest, keeping the one asked about.
    static func rows(_ answer: AskAnswer) -> [AskRow] {
        var rows = Array(answer.rows.prefix(4))
        if let id = answer.highlightedRowID, !rows.contains(where: { $0.id == id }),
            let highlighted = answer.rows.first(where: { $0.id == id })
        {
            rows[rows.count - 1] = highlighted
        }
        return rows
    }

    public var body: some View {
        let currency = text.format.currency
        let rows = Self.rows(answer)
        let largest = max(rows.map(\.amount).max() ?? 1, 1)
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: MoneyFormat.amount(answer.total, currency: currency))
                    .font(.largeTitle.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(answer.isEmpty ? PennyColor.secondaryLabel : PennyColor.label)
                Text(verbatim: text.scopeLine(answer))
                    .font(.subheadline)
                    .foregroundStyle(PennyColor.secondaryLabel)
                if answer.entries.isEmpty, !rows.isEmpty {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                        ForEach(rows) { row in
                            let dimmed = answer.highlightedRowID.map { $0 != row.id } ?? false
                            GridRow {
                                Text(verbatim: row.name).lineLimit(1)
                                GeometryReader { proxy in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(PennyColor.fill)
                                        Capsule()
                                            .fill(color(row).opacity(dimmed ? 0.55 : 1))
                                            .frame(
                                                width: max(6, proxy.size.width * Double(row.amount) / Double(largest)))
                                    }
                                }
                                .frame(height: 8)
                                Text(verbatim: MoneyFormat.amount(row.amount, currency: currency))
                                    .monospacedDigit()
                                    .gridColumnAlignment(.trailing)
                            }
                            .foregroundStyle(dimmed ? PennyColor.secondaryLabel : PennyColor.label)
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .font(.subheadline)
                    .padding(.top, 10)
                } else if let first = answer.entries.first {
                    Text(verbatim: "\(first.title) · \(text.format.day(first.date))")
                        .font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel)
                        .padding(.top, 6)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(PennyColor.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityElement(children: .combine)
            HStack(spacing: 10) { actions }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(PennyColor.label)
        }
        .padding(.vertical, 4)
    }

    private func color(_ row: AskRow) -> Color {
        guard !row.color.isEmpty else { return PennyColor.tint }
        return EntryText.color(report.categories.first { $0.id == row.id }, id: row.id)
    }
}
