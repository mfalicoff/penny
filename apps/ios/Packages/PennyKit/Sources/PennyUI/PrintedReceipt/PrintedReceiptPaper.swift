import Foundation
import PennyDesign
import SwiftUI

/// The receipt's thermal paper (MAZ-296, the receipt cards and `assets/receipt.css`): a till
/// receipt in SF Mono, with the Penny mark, the header, one line per expense, the total, each
/// member's share, Settle up and the footer with its barcode, and a torn bottom edge. The Subtotals
/// slip has the same header, then By category and By person, and is torn at the top too.
///
/// The paper is the same in light and dark (a touch dimmer at night), because it's the picture
/// that gets shared; the shared image, the PDF and the print are always the light paper.
struct PrintedReceiptPaper: View {
    enum Slip: Hashable { case receipt, subtotals }

    let content: PrintedReceiptContent
    var slip: Slip = .receipt
    /// The dimmer paper of dark mode, on screen only.
    var dimmed = false
    /// The torn bottom edge; false while the paper is still feeding (it tears off at the end).
    var torn = true

    /// The paper's width in points, as on the cards.
    static let width: CGFloat = 300
    static let fontSize: CGFloat = 12
    /// One monospaced character at `fontSize`, for the date column (6ch).
    static let character: CGFloat = 7.22
    /// How deep the torn edge's teeth are, and how far apart.
    static let tooth: CGFloat = 6

    static let paper = Color(red: 0xFB / 255, green: 0xFA / 255, blue: 0xF6 / 255)
    static let dimPaper = Color(red: 0xEF / 255, green: 0xEB / 255, blue: 0xE3 / 255)
    static let ink = Color(red: 0x1F / 255, green: 0x1D / 255, blue: 0x1A / 255)
    static let ink2 = Color(red: 0x6A / 255, green: 0x65 / 255, blue: 0x5E / 255)

    private var font: Font { .system(size: Self.fontSize, design: .monospaced) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch slip {
            case .receipt: receipt
            case .subtotals: subtotals
            }
        }
        .font(font)
        .monospacedDigit()
        .lineSpacing(2)
        .foregroundStyle(Self.ink)
        .padding(.horizontal, 18)
        .padding(.top, slip == .subtotals ? 30 : 22)
        .padding(.bottom, 30)
        .frame(width: Self.width, alignment: .top)
        .background(dimmed ? Self.dimPaper : Self.paper)
        .clipShape(TornEdge(top: slip == .subtotals, bottom: torn, tooth: Self.tooth))
        .environment(\.colorScheme, .light)
    }

    // MARK: Receipt

    @ViewBuilder private var receipt: some View {
        head(content.kind)
        if content.isEmpty {
            VStack(spacing: 0) {
                Text("- - -").font(.system(size: 31, design: .monospaced)).tracking(6).foregroundStyle(Self.ink2)
                Text("NO SHARED EXPENSES").bold().padding(.top, 10)
                Text("in \(content.emptyPeriod)").font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Self.ink2)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 14)
            .padding(.bottom, 6)
        } else {
            ForEach(content.lines) { line in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(line.date).lineLimit(1).fixedSize().frame(width: Self.character * 6, alignment: .leading)
                        Text(line.title).lineLimit(1).truncationMode(.tail)
                        Spacer(minLength: 0)
                        Text(line.amount).layoutPriority(1)
                    }
                    Text(line.detail)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Self.ink2)
                        .lineSpacing(0)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, Self.character * 6 + 10)
                        .padding(.top, 1)
                        .padding(.bottom, 5)
                }
                .accessibilityElement(children: .combine)
            }
        }
        rule
        pair(content.count, content.currency)
        double
        HStack {
            Text("TOTAL")
            Spacer()
            Text(content.total)
        }
        .font(.system(size: 17.4, weight: .bold, design: .monospaced))
        .padding(.vertical, 2)
        double
        if !content.shares.isEmpty {
            rule
            heading("EACH MEMBER'S SHARE")
            ForEach(content.shares) { pair($0.name, $0.amount).padding(.leading, Self.character * 2) }
        }
        rule
        if content.settle.isEmpty {
            Text("Nothing to settle").frame(maxWidth: .infinity)
        } else {
            heading(content.settleTitle)
            ForEach(content.settle) { pair($0.name, $0.amount).padding(.leading, Self.character * 2) }
        }
        rule
        footer
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Text("*** THANK YOU FOR ***\nSPLITTING WITH PENNY")
                .bold()
                .tracking(0.7)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
            Barcode().fill(Self.ink).frame(height: 44).padding(.horizontal, 8).padding(.top, 12).padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(content.code).font(.system(size: 10.8, design: .monospaced)).tracking(3.2)
            Text("Penny records who paid.\nIt never moves money.")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Self.ink2)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Subtotals

    @ViewBuilder private var subtotals: some View {
        head("Subtotals")
        heading("BY CATEGORY")
        VStack(alignment: .leading, spacing: 2) {
            ForEach(content.categories) { category in
                pair(category.name, category.amount)
                DottedBar()
                    .fill(Self.ink)
                    .frame(width: (Self.width - 36) * CGFloat(max(category.percent, 2)) / 100, height: 6)
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
        }
        .padding(.top, 4)
        rule
        heading("BY PERSON")
        Grid(alignment: .trailing, horizontalSpacing: Self.character * 1.6, verticalSpacing: 2) {
            GridRow {
                Color.clear.frame(height: 1).gridColumnAlignment(.leading)
                ForEach(["PAID", "SHARE", "NET"], id: \.self) {
                    Text($0).font(.system(size: 10.8, design: .monospaced)).foregroundStyle(Self.ink2)
                }
            }
            ForEach(content.people) { person in
                GridRow {
                    Text(person.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    Text(person.paid)
                    Text(person.share)
                    Text(person.net).bold()
                }
            }
        }
        .padding(.top, 4)
        rule
        HStack {
            Text("TOTAL")
            Spacer()
            Text(content.total).bold()
        }
        Text("\(content.subtotalsNote)\nNet is paid minus share.")
            .font(.system(size: 10.5, design: .monospaced))
            .foregroundStyle(Self.ink2)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
    }

    // MARK: Pieces

    @ViewBuilder private func head(_ kind: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "leaf.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(dimmed ? Self.dimPaper : Self.paper)
                    .frame(width: 18, height: 18)
                    .background(Self.ink, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text("PENNY").bold().tracking(2.2)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Penny")
            Text(content.name.uppercased())
                .font(.system(size: 21, weight: .bold, design: .monospaced))
                .tracking(1.3)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            Text(kind.uppercased()).tracking(1.4).padding(.top, 2)
            if !content.period.isEmpty {
                Text(content.period).bold().multilineTextAlignment(.center).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        rule
        pair(content.stampDate, content.stampTime)
        pair(content.members, content.currency)
        rule
    }

    private func heading(_ text: String) -> some View {
        Text(text).bold().tracking(1).padding(.top, 2).accessibilityAddTraits(.isHeader)
    }

    private func pair(_ leading: String, _ trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(leading).lineLimit(1)
            Spacer(minLength: 0)
            Text(trailing).layoutPriority(1)
        }
    }

    /// The dashed rule between sections.
    private var rule: some View {
        Dashes().stroke(Self.ink.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [4.5, 3]))
            .frame(height: 1.5)
            .padding(.vertical, 10)
            .accessibilityHidden(true)
    }

    /// The double rule around the total.
    private var double: some View {
        VStack(spacing: 1.4) {
            Rectangle().frame(height: 1.3)
            Rectangle().frame(height: 1.3)
        }
        .foregroundStyle(Self.ink.opacity(0.9))
        .padding(.vertical, 10)
        .accessibilityHidden(true)
    }
}

/// A rectangle whose bottom (and, for the Subtotals slip, top) edge is torn: triangular teeth
/// `tooth` deep and twice that apart, as the cards' conic mask draws them.
nonisolated struct TornEdge: Shape {
    var top: Bool
    var bottom: Bool
    var tooth: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = tooth * 2
        let count = max(1, Int((rect.width / step).rounded()))
        let width = rect.width / CGFloat(count)
        if top {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY + tooth))
            for index in 0..<count {
                let x = rect.minX + CGFloat(index) * width
                path.addLine(to: CGPoint(x: x + width / 2, y: rect.minY))
                path.addLine(to: CGPoint(x: x + width, y: rect.minY + tooth))
            }
        } else {
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        if bottom {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tooth))
            for index in (0..<count).reversed() {
                let x = rect.minX + CGFloat(index) * width
                path.addLine(to: CGPoint(x: x + width / 2, y: rect.maxY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY - tooth))
            }
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// A line across the middle, for the dashed rule.
nonisolated private struct Dashes: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// The footer's barcode: the cards' repeating pattern of bars (2, 1, 3 and 1 wide in 17).
nonisolated private struct Barcode: Shape {
    static let bars: [(x: CGFloat, width: CGFloat)] = [(0, 2), (5, 1), (8, 3), (13, 1)]

    func path(in rect: CGRect) -> Path {
        var path = Path()
        var origin = rect.minX
        while origin < rect.maxX {
            for bar in Self.bars where origin + bar.x < rect.maxX {
                path.addRect(
                    CGRect(
                        x: origin + bar.x, y: rect.minY, width: min(bar.width, rect.maxX - origin - bar.x),
                        height: rect.height))
            }
            origin += 17
        }
        return path
    }
}

/// The Subtotals bar: dots 3 wide, 1 apart.
nonisolated private struct DottedBar: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        var x = rect.minX
        while x < rect.maxX {
            path.addRect(CGRect(x: x, y: rect.minY, width: min(3, rect.maxX - x), height: rect.height))
            x += 4
        }
        return path
    }
}
