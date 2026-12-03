import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

// Ask Penny's open-ended questions (MAZ-298, the open-ended cards): the "Looking into it" card
// with Stop, the reasoned answer with its checked line or the note about a figure left out,
// Based on, the refusal outside Penny's data, and the iPad's figure detail.

/// Scrolls Activity's list to a row id (a figure tapped in an answer scrolls Based on into view).
struct AskScroll {
    let scroll: @MainActor (String) -> Void

    init(_ scroll: @escaping @MainActor (String) -> Void) {
        self.scroll = scroll
    }
}

extension EnvironmentValues {
    @Entry var askScroll = AskScroll { _ in }
}

/// While the model looks into a question (`iphone-ask-investigating`): "Looking into it…" and
/// Stop, the last three tool calls in Penny's words (done ones checked in copper, the current one
/// with a spinner) and the answer's placeholder lines. Once sentences are checked, they replace
/// the lines and placeholder, one after another.
struct AskInvestigatingCard: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let steps: [AskStep]
    let sentences: [AskSentence]
    @State private var sweep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label {
                    Text("Looking into it…").foregroundStyle(PennyColor.secondaryLabel)
                } icon: {
                    Image(systemName: "sparkles").foregroundStyle(PennyColor.tint)
                }
                .accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength: 8)
                Button {
                    withAnimation(Motion.animation(.quick, reduceMotion: reduceMotion)) { shell.ask.stop() }
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .labelStyle(AskStopLabelStyle())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PennyColor.label)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 34)
                        .background(PennyColor.fill, in: Capsule())
                        .frame(minHeight: Metrics.minTouchTarget)
                        .contentShape(Capsule())
                }
                .buttonStyle(.pennyPress)
                .accessibilityHint("Stops looking and keeps your question")
                .accessibilityIdentifier("ask.stop")
            }
            if sentences.isEmpty {
                lines
                placeholder
                    .transition(.opacity)
            } else {
                AskAnswerText(sentences: sentences, subjects: [], figures: [])
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 12)
        .animation(Motion.movement(.standard, reduceMotion: reduceMotion), value: steps.map(\.id))
        .animation(Motion.movement(.standard, reduceMotion: reduceMotion), value: sentences.map(\.id))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask.investigating")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.Easing.linear.animation(.linger).speed(1 / 1.2).repeatForever(autoreverses: false)) {
                sweep = true
            }
        }
        .onChange(of: steps.last?.id) {
            // VoiceOver reads each new line once (motion.md, open-ended questions).
            if let step = steps.last { AccessibilityNotification.Announcement(step.doing).post() }
        }
    }

    /// At most the last three lines; earlier ones scroll out of the card.
    private var lines: some View {
        let shown = steps.suffix(3)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(shown) { step in
                let current = step.id == steps.last?.id
                HStack(spacing: 14) {
                    Group {
                        if current {
                            AskSpinner()
                        } else {
                            Image(systemName: "checkmark")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(PennyColor.tint)
                        }
                    }
                    .frame(width: 24)
                    .accessibilityHidden(true)
                    Text(current ? step.doing : step.done)
                        .foregroundStyle(current ? PennyColor.label : PennyColor.secondaryLabel)
                        .contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ask.step.\(step.id)")
                .transition(
                    reduceMotion
                        ? .opacity : .opacity.combined(with: .offset(y: Motion.Distance.nudge)))
            }
        }
    }

    private var placeholder: some View {
        // The card's three lines: nearly full, three quarters and half the width.
        VStack(alignment: .leading, spacing: 12) {
            ForEach([0.94, 0.78, 0.5], id: \.self) { fraction in
                Color.clear.frame(height: 14)
                    .overlay(alignment: .leading) {
                        GeometryReader { proxy in bar.frame(width: proxy.size.width * fraction) }
                    }
            }
        }
        .padding(.top, 4)
        .accessibilityHidden(true)
    }

    private var bar: some View {
        Capsule()
            .fill(PennyColor.fill)
            .overlay {
                GeometryReader { proxy in
                    LinearGradient(
                        colors: [.clear, PennyColor.tint.opacity(0.12), .clear], startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: proxy.size.width * 0.6)
                    .offset(x: sweep ? proxy.size.width : -proxy.size.width * 0.6)
                }
                .clipShape(Capsule())
            }
            .frame(maxWidth: .infinity)
            .frame(height: 14)
    }
}

/// Stop's square before its word.
private struct AskStopLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.font(.system(size: 9, weight: .bold))
            configuration.title
        }
    }
}

/// The current line's spinner: turns continuously (800 ms), a still dot under Reduce Motion.
private struct AskSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var turning = false

    var body: some View {
        if reduceMotion {
            Circle().fill(PennyColor.tint).frame(width: 8, height: 8)
        } else {
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(PennyColor.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .background(Circle().stroke(PennyColor.fill, lineWidth: 2.5))
                .frame(width: 20, height: 20)
                .rotationEffect(.degrees(turning ? 360 : 0))
                .onAppear {
                    withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { turning = true }
                }
        }
    }
}

/// The answer's paragraphs: its confirmed figures in bold, the categories, merchants and trips it
/// names in semibold. A figure that's in Based on is a link: tapping it scrolls Based on into
/// view and highlights its row.
struct AskAnswerText: View {
    let sentences: [AskSentence]
    let subjects: [String]
    /// Based on, to link each figure to its row.
    let figures: [AskFigure]
    var tapped: (Int) -> Void = { _ in }

    static let scheme = "penny-ask-figure"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(Self.paragraphs(sentences).enumerated()), id: \.offset) { _, paragraph in
                Text(attributed(paragraph))
                    .font(.title3)
                    .foregroundStyle(PennyColor.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .tint(PennyColor.label)
            }
        }
        .environment(
            \.openURL,
            OpenURLAction { url in
                guard url.scheme == Self.scheme, let index = Int(url.host() ?? "") else { return .systemAction }
                tapped(index)
                return .handled
            }
        )
        .accessibilityIdentifier("ask.sentence")
    }

    static func paragraphs(_ sentences: [AskSentence]) -> [[AskSentence]] {
        var result: [[AskSentence]] = []
        for sentence in sentences {
            if sentence.startsParagraph || result.isEmpty {
                result.append([sentence])
            } else {
                result[result.count - 1].append(sentence)
            }
        }
        return result
    }

    private func attributed(_ paragraph: [AskSentence]) -> AttributedString {
        var text = AttributedString()
        for (index, sentence) in paragraph.enumerated() {
            var piece = AttributedString((index > 0 ? " " : "") + sentence.text)
            for name in subjects {
                var start = piece.startIndex
                while let range = piece[start...].range(of: name) {
                    piece[range].font = .title3.weight(.semibold)
                    start = range.upperBound
                }
            }
            // Every place a confirmed figure is written, even when it's written twice.
            for figure in Set(sentence.figures) {
                var start = piece.startIndex
                while let range = piece[start...].range(of: figure) {
                    piece[range].inlinePresentationIntent = .stronglyEmphasized
                    if let row = Self.row(for: figure, in: figures) {
                        piece[range].link = URL(string: "\(Self.scheme)://\(row)")
                        piece[range].underlineStyle = nil
                    }
                    start = range.upperBound
                }
            }
            text += piece
        }
        return text
    }

    /// The Based on row a figure as written belongs to: the first whose amount it writes.
    static func row(for written: String, in figures: [AskFigure]) -> Int? {
        let digits = written.filter(\.isNumber)
        return figures.firstIndex { figure in
            let amount = String(figure.amount.magnitude)
            return !digits.isEmpty && (amount == digits || amount.hasPrefix(digits) && digits.count >= 3)
        }
    }
}

/// A reasoned answer (`iphone-ask-reasoned`, `iphone-ask-long`, `iphone-ask-unchecked`): the
/// paragraphs, the checked line or the note, Based on and the follow-ups.
struct AskReasonedSections: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.askScroll) private var askScroll
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass
    let reasoned: AskReasoned
    let ledger: Ledger
    let selects: Bool
    @State private var highlighted: String?
    @State private var revealed = false

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 0) {
                AskAnswerText(sentences: reasoned.sentences, subjects: reasoned.subjects, figures: reasoned.figures) {
                    index in highlight(index)
                }
                if reasoned.leftOut > 0 {
                    AskLeftOutNote(count: reasoned.leftOut)
                        .padding(.top, 18)
                } else if reasoned.checked > 0 {
                    Divider().padding(.top, 20)
                    Label {
                        Text(Self.checkedLine(reasoned.checked))
                            .foregroundStyle(PennyColor.secondaryLabel)
                    } icon: {
                        Image(systemName: "checkmark.circle").foregroundStyle(PennyColor.income)
                    }
                    .font(.subheadline)
                    .padding(.top, 14)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("ask.checked")
                }
            }
            .padding(.vertical, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ask.reasoned")
            // VoiceOver reads the answer once, when it's complete.
            .onAppear { AccessibilityNotification.Announcement(reasoned.text).post() }
        }
        if !reasoned.figures.isEmpty {
            let report = shell.report(ledger)
            let currency = ledger.currency.rawValue
            Section {
                ForEach(reasoned.figures) { figure in
                    AskFigureRow(
                        figure: figure, currency: currency, report: report, highlighted: isHighlighted(figure)
                    ) {
                        shell.openFigure(figure, selects: selects)
                    }
                    .id(Self.rowID(figure))
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 12))
                    .accessibilityIdentifier("ask.figure.\(OverviewText.identifier(figure.id))")
                }
            } header: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Based on").cardSectionHeader()
                    Spacer()
                    if Self.showsHint(reasoned, compact: sizeClass != .regular) {
                        Text("Tap a figure to see its entries")
                            .font(.footnote)
                            .foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                .accessibilityIdentifier("ask.basedOn")
            }
            .opacity(revealed || reduceMotion ? 1 : 0)
            .onAppear {
                withAnimation(Motion.movement(.standard, reduceMotion: reduceMotion)?.delay(0.12)) {
                    revealed = true
                }
            }
        }
        if !reasoned.followUps.isEmpty {
            Section {
                AskFollowUps(followUps: reasoned.followUps, ledger: ledger)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            .listSectionSeparator(.hidden)
        }
    }

    static func rowID(_ figure: AskFigure) -> String { "ask.figureRow.\(figure.id)" }

    /// Tapped in the answer a moment ago, or (iPad) the figure in the detail column.
    private func isHighlighted(_ figure: AskFigure) -> Bool {
        if highlighted == figure.id { return true }
        return selects && shell.askFigure?.id == figure.id && shell.activitySelection == nil
    }

    /// "All 7 figures checked against your entries".
    static func checkedLine(_ count: Int) -> String {
        count == 1 ? "The figure checked against your entries" : "All \(count) figures checked against your entries"
    }

    /// The hint shows on iPhone under a short answer that left nothing out (`iphone-ask-reasoned`).
    static func showsHint(_ reasoned: AskReasoned, compact: Bool) -> Bool {
        compact && reasoned.leftOut == 0 && reasoned.figures.count <= 4
    }

    /// A figure tapped in the answer: Based on scrolls into view and its row highlights, then fades.
    private func highlight(_ index: Int) {
        guard reasoned.figures.indices.contains(index) else { return }
        let figure = reasoned.figures[index]
        shell.ask.noteAction()
        askScroll.scroll(Self.rowID(figure))
        highlighted = figure.id
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation(Motion.movement(.emphasized, reduceMotion: reduceMotion)) {
                if highlighted == figure.id { highlighted = nil }
            }
        }
    }
}

/// "I couldn't confirm one figure, so I left it out." (`iphone-ask-unchecked`): gray, never red.
struct AskLeftOutNote: View {
    let count: Int

    static func title(_ count: Int) -> String {
        count == 1
            ? "I couldn't confirm one figure, so I left it out."
            : "I couldn't confirm \(count) figures, so I left them out."
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(PennyColor.secondaryLabel)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(Self.title(count))
                    .font(.body)
                    .foregroundStyle(PennyColor.label)
                Text("Penny shows only figures it could check against your entries.")
                    .font(.subheadline)
                    .foregroundStyle(PennyColor.secondaryLabel)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask.leftOut")
    }
}

/// One Based on row: the figure's tile, its name and scope, its source or comparison, the amount
/// and its change.
struct AskFigureRow: View {
    let figure: AskFigure
    let currency: String
    let report: LedgerReport
    let highlighted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                AskFigureTile(symbol: figure.symbol, report: report)
                VStack(alignment: .leading, spacing: 2) {
                    Text(figure.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(PennyColor.label)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(figure.detail)
                        .font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(MoneyFormat.amount(figure.amount, currency: currency))
                        .font(.body.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(PennyColor.label)
                    if let change = figure.change {
                        Text(change)
                            .font(.subheadline)
                            .monospacedDigit()
                            .foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                // The amount and its change keep their width; the name gives way.
                .fixedSize()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PennyColor.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(highlighted ? PaletteToken.tintSoft.value.color : PennyColor.surface)
        .accessibilityElement(children: .combine)
        .accessibilityHint(figure.destination == .recurring ? "Opens Recurring" : "Shows its entries")
    }
}

/// A figure's tile: copper for a period's spending, gray for what it's compared with, the
/// category's color for a category or merchant.
struct AskFigureTile: View {
    let symbol: AskFigure.Symbol
    let report: LedgerReport
    @ScaledMetric(relativeTo: .body) private var size: Double = 40

    var body: some View {
        let (glyph, color) = style
        Image(systemName: glyph)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(Color.white)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }

    private var style: (String, Color) {
        switch symbol {
        case .spending: ("chart.pie", PennyColor.tint)
        case .comparison: ("calendar", PennyColor.tertiaryLabel)
        case .category(let id, let icon, let dimmed):
            (
                CategoryStyle.symbol(forIonicon: icon),
                dimmed ? PennyColor.tertiaryLabel : EntryText.color(report.categories.first { $0.id == id }, id: id)
            )
        case .repeating(let dimmed): ("arrow.2.squarepath", dimmed ? PennyColor.tertiaryLabel : PennyColor.tint)
        case .trip: ("airplane", PennyColor.tint)
        case .household: ("person.2", PennyColor.tint)
        }
    }
}

/// Outside Penny's data (`iphone-ask-out-of-scope`): a polite refusal in Penny's words, questions
/// it can answer, and Search for the question's words.
struct AskOutOfScopeSections: View {
    @Environment(ShellModel.self) private var shell
    @ScaledMetric(relativeTo: .title) private var tile: Double = 56
    let question: String
    let context: (ledger: AskLedger, format: AskFormat)
    let ledger: Ledger

    static let title = "That's outside what I can answer"
    static let message =
        "Penny doesn't give investing or financial advice. It can tell you about your own entries: what you spent, what changed and what repeats."

    var body: some View {
        Section {
            VStack(spacing: 0) {
                Image(systemName: "sparkles")
                    .font(.system(size: tile * 0.42, weight: .regular))
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .frame(width: tile, height: tile)
                    .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: tile * 0.3, style: .continuous))
                    .accessibilityHidden(true)
                Text(Self.title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(PennyColor.label)
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                Text(Self.message)
                    .font(.body)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ask.outOfScope")
        }
        let words = AskText.outOfScopeWords(question)
        let year = context.format.today.year
        AskSuggestionsSection(
            title: "Try instead",
            suggestions: [
                AskSuggestion(
                    id: "invested", title: "How much did I invest this year?", symbol: .trend,
                    query: .total(AskScope(period: .year(year), kind: .investment)))
            ],
            ledger: ledger, open: [.cutBack],
            extra: ("Search for “\(words)”", { shell.ask.turnOff(&shell.activityFilters, searching: words) }))
    }
}

/// iPad: a Based on figure's entries in the detail column (`ipad-ask-reasoned`), with Show in
/// Activity to open its filter in the list.
struct AskFigureDetail: View {
    @Environment(ShellModel.self) private var shell
    let figure: AskFigure
    let ledger: Ledger

    var body: some View {
        let report = shell.report(ledger)
        let currency = ledger.currency.rawValue
        let entries =
            figure.filters.map { filters in
                report.recorded.filter { filters.admits($0) && !$0.isExpectedIncome(today: shell.today) }
                    .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id < $1.id }
            } ?? []
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        AskFigureTile(symbol: figure.symbol, report: report).scaleEffect(1.3).padding(6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(figure.title).font(.title.weight(.bold)).foregroundStyle(PennyColor.label)
                            Text(figure.filters?.kind.map(Self.kindLine) ?? figure.detail)
                                .font(.body).foregroundStyle(PennyColor.secondaryLabel)
                        }
                    }
                    Text(MoneyFormat.amount(figure.amount, currency: currency))
                        .font(.system(size: 64, weight: .bold))
                        .monospacedDigit()
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(PennyColor.label)
                        .padding(.top, 8)
                    Text(Self.summary(figure, count: entries.count))
                        .font(.body)
                        .foregroundStyle(PennyColor.secondaryLabel)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ask.figureDetail")
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            }
            .listSectionSeparator(.hidden)
            if !entries.isEmpty {
                Section {
                    ForEach(entries.prefix(AskLedger.entryLimit)) { entry in
                        Button {
                            if entry.source == .personal {
                                shell.activitySelection = entry.id
                            } else {
                                shell.route.push(ActivityRoute.destination(entry))
                            }
                        } label: {
                            EntryRow(entry: entry, report: report, currency: currency, showsDate: true)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
                    }
                }
            }
            if let filters = figure.filters {
                Section {
                    Button {
                        shell.showInActivity(filters)
                    } label: {
                        Label("Show in Activity", systemImage: "list.bullet")
                            .font(.headline)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 22)
                            .frame(minHeight: 52)
                            .background(PennyColor.tint, in: Capsule())
                    }
                    .buttonStyle(.pennyPress)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                    .accessibilityIdentifier("ask.showInActivity")
                }
                .listSectionSeparator(.hidden)
            }
        }
        .insetGroupedList()
        .toolbarTitleDisplayModeInline()
    }

    /// "Expenses · your share".
    static func kindLine(_ kind: EntryKind) -> String {
        switch kind {
        case .expense: "Expenses · your share"
        case .income: "Income"
        case .investment: "Investments"
        }
    }

    /// "2 entries · $54.00 on Oct 1–9".
    static func summary(_ figure: AskFigure, count: Int) -> String {
        let noun = count == 1 ? "entry" : "entries"
        return ["\(count) \(noun)", figure.detail.hasPrefix("Expenses") ? nil : figure.detail]
            .compactMap(\.self).joined(separator: " · ")
    }
}
