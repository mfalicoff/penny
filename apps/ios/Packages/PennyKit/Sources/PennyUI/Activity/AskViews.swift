import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The Ask button at the trailing end of Activity's search field (`iphone-ask-button`,
/// `ipad-ask-button`): the sparkles, gray when off, white on copper when on. Always shown (owner
/// decision on the cards, 2026-12-02).
struct AskButton: View {
    // Passed in: the iPhone bar sits outside the screen's environment.
    let shell: ShellModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// iPad's field draws a rounded square; iPhone's capsule a circle.
    var compact = false

    var body: some View {
        let on = shell.ask.isOn
        Button {
            withAnimation(Motion.animation(.quick, reduceMotion: reduceMotion)) {
                shell.ask.toggle(&shell.activityFilters)
            }
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: compact ? 15 : 17, weight: .semibold))
                .foregroundStyle(on ? Color.white : PennyColor.secondaryLabel)
                .frame(width: compact ? 32 : 36, height: compact ? 32 : 36)
                .background {
                    if compact {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(on ? PennyColor.tint : Color.clear)
                    } else {
                        Circle().fill(on ? PennyColor.tint : PennyColor.fill)
                    }
                }
                .contentShape(Rectangle())
                .frame(minWidth: Metrics.minTouchTarget, minHeight: Metrics.minTouchTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask Penny")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityHint(on ? "Switches back to search" : "Ask a question about your spending")
        .accessibilityIdentifier("ask.button")
    }
}

/// The field's leading glyph: the magnifier, or the copper sparkles while Ask is on.
struct AskFieldGlyph: View {
    let on: Bool

    var body: some View {
        Image(systemName: on ? "sparkles" : "magnifyingglass")
            .foregroundStyle(on ? PennyColor.tint : PennyColor.secondaryLabel)
            .contentTransition(.opacity)
            .accessibilityHidden(true)
    }
}

/// The field's placeholder in each mode.
enum AskFieldText {
    static func placeholder(ask: AskModel, search: String) -> String {
        guard ask.isOn else { return search }
        return ask.typesQuestions ? "Ask about your spending" : "Pick a question"
    }
}

extension ShellModel {
    /// Return in the field while Ask is on: the model answers from the ledger on this device.
    func submitAsk() {
        guard let ledger = workspace.load.ledger else { return }
        askFigure = nil
        ask.submit { query in await self.askContext(ledger, query: query) }
    }

    /// A suggested question or a follow-up, answered from its query without the model.
    func pickAsk(_ suggestion: AskSuggestion, ledger: Ledger) {
        askFigure = nil
        ask.pick(suggestion) { query in await self.askContext(ledger, query: query) }
    }

    /// An open-ended question or follow-up: the model looks into it.
    func pickOpenAsk(_ question: AskOpenQuestion, ledger: Ledger) {
        askFigure = nil
        ask.pick(question) { query in await self.askContext(ledger, query: query) }
    }

    /// The field's text: the question while Ask is on, the search otherwise.
    var activityFieldText: Binding<String> {
        Binding(
            get: { self.ask.isOn ? self.ask.text : self.activityFilters.query },
            set: { value in
                if self.ask.isOn {
                    self.ask.text = value
                    self.ask.textChanged(&self.activityFilters)
                } else {
                    self.activityFilters.query = value
                }
            })
    }

    /// The field's × while Ask is on: clears the field and switches back to search.
    func clearActivityField() {
        if ask.isOn {
            ask.text = ""
            ask.turnOff(&activityFilters)
        } else {
            activityFilters.query = ""
        }
    }
}

/// Ask's results area, in place of Activity's list (`iphone-ask-*`, `ipad-ask-*` cards): the
/// "Ask Penny" line, then the suggested questions, the working card or the answer.
struct AskSections: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let ledger: Ledger
    /// iPad: an answer's entries open beside the list.
    let selects: Bool

    var body: some View {
        let ask = shell.ask
        let context = AskSections.context(ledger, shell: shell)
        Section {
            AskHeader(typesQuestions: ask.typesQuestions)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 0, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
        }
        .listSectionSeparator(.hidden)
        Group {
            switch ask.phase {
            case .suggestions:
                if ask.typesQuestions {
                    // Open-ended questions above the fixed ones (`iphone-ask-open-suggestions`).
                    AskOpenSuggestionsSection(
                        questions: AskOpenQuestion.suggested(context.ledger, format: context.format), ledger: ledger)
                }
                AskSuggestionsSection(
                    title: ask.typesQuestions ? "Quick answers" : "Pick a question",
                    detail: ask.typesQuestions ? "exact, and they work offline" : nil,
                    suggestions: AskSuggestion.fixed(context.ledger, format: context.format), ledger: ledger)
                if ask.typesQuestions {
                    Section {
                        Text(
                            "Every number comes from your entries, and Penny lists the ones it used. Questions and answers stay on this \(AskDevice.name)."
                        )
                        .font(.subheadline)
                        .foregroundStyle(PennyColor.secondaryLabel)
                        .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                        .listRowBackground(Color.clear)
                    }
                    .listSectionSeparator(.hidden)
                } else {
                    Section {
                        AskUnavailableNote(availability: ask.availability)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                    .listSectionSeparator(.hidden)
                }
            case .working(let question, let query):
                AskQuestionLine(question: question)
                Section {
                    AskWorkingCard(text: AskText(ledger: context.ledger, format: context.format).working(query))
                }
            case .investigating(let question, let open, let steps, let sentences):
                AskQuestionLine(question: question)
                // One of Penny's queries alone reads as the working card; an investigation, as its
                // progress lines with Stop (`iphone-ask-investigating`).
                if !open, sentences.isEmpty, steps.count <= 1, steps.allSatisfy({ $0.query != nil }) {
                    Section {
                        AskWorkingCard(
                            text: AskText(ledger: context.ledger, format: context.format).working(steps.first?.query))
                    }
                } else {
                    Section {
                        AskInvestigatingCard(steps: steps, sentences: sentences)
                    }
                }
            case .answered(let question, .reasoned(let reasoned)):
                AskQuestionLine(question: question)
                AskReasonedSections(reasoned: reasoned, ledger: ledger, selects: selects)
            case .answered(let question, .outOfScope):
                AskQuestionLine(question: question)
                AskOutOfScopeSections(question: question, context: context, ledger: ledger)
            case .answered(let question, .answer(let answer, let sentence)):
                AskQuestionLine(question: question)
                AskAnswerSections(
                    answer: answer, sentence: sentence, text: AskText(ledger: context.ledger, format: context.format),
                    ledger: ledger, selects: selects)
            case .answered(let question, .cannotAnswer):
                AskQuestionLine(question: question)
                AskCannotAnswerSections(question: question, context: context, ledger: ledger)
            }
        }
        .transition(Motion.transition(edge: .bottom, reduceMotion: reduceMotion))
    }

    /// The ledger and formats the suggestions and texts read; amounts come later, from the
    /// answer itself.
    static func context(_ ledger: Ledger, shell: ShellModel) -> (ledger: AskLedger, format: AskFormat) {
        let households = shell.households.households.map { AskHousehold(id: $0.id, name: $0.name) }
        return (
            AskLedger(report: shell.report(ledger), today: shell.today, households: households),
            AskFormat(currency: ledger.currency.rawValue, today: shell.today)
        )
    }
}

/// "iPhone" or "iPad", for "answered on this iPhone".
enum AskDevice {
    static var name: String {
        #if os(iOS)
            UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
            "device"
        #endif
    }
}

/// "✦ Ask Penny · answered on this iPhone" or "· suggested questions".
private struct AskHeader: View {
    let typesQuestions: Bool

    var body: some View {
        Label {
            Text(typesQuestions ? "Ask Penny · answered on this \(AskDevice.name)" : "Ask Penny · suggested questions")
                .foregroundStyle(PennyColor.secondaryLabel)
        } icon: {
            Image(systemName: "sparkles").foregroundStyle(PennyColor.tint)
        }
        .font(.subheadline)
        .accessibilityIdentifier("ask.header")
    }
}

/// The question in quotes, over its answer.
struct AskQuestionLine: View {
    let question: String

    var body: some View {
        Section {
            Text("“\(question)”")
                .font(.body)
                .foregroundStyle(PennyColor.secondaryLabel)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 0, trailing: 4))
                .listRowBackground(Color.clear)
                .accessibilityLabel("You asked: \(question)")
                .accessibilityIdentifier("ask.question")
        }
        .listSectionSeparator(.hidden)
    }
}

/// A list of questions, each a row with its copper glyph and a chevron.
struct AskSuggestionsSection: View {
    static let rowInsets = EdgeInsets(top: 3, leading: 16, bottom: 3, trailing: 16)
    @Environment(ShellModel.self) private var shell
    let title: String
    /// " · exact, and they work offline" after the title.
    var detail: String?
    let suggestions: [AskSuggestion]
    let ledger: Ledger
    /// Open-ended questions after the suggestions (Try instead, outside Penny's data).
    var open: [AskOpenQuestion] = []
    var extra: (title: String, action: () -> Void)?

    var body: some View {
        Section {
            ForEach(suggestions) { suggestion in
                AskQuestionRow(title: suggestion.title, symbol: AskSymbol.name(suggestion.symbol)) {
                    shell.pickAsk(suggestion, ledger: ledger)
                }
                .listRowInsets(Self.rowInsets)
                .accessibilityIdentifier("ask.suggestion.\(suggestion.id)")
            }
            ForEach(open) { question in
                AskQuestionRow(title: question.title, symbol: AskSymbol.name(question.symbol)) {
                    shell.pickOpenAsk(question, ledger: ledger)
                }
                .listRowInsets(Self.rowInsets)
                .accessibilityIdentifier("ask.open.\(question.id)")
            }
            if let extra {
                AskQuestionRow(title: extra.title, symbol: "magnifyingglass", action: extra.action)
                    .listRowInsets(Self.rowInsets)
                    .accessibilityIdentifier("ask.searchWords")
            }
        } header: {
            AskGroupHeader(title: title, detail: detail)
        }
    }
}

enum AskSymbol {
    static func name(_ symbol: AskSuggestion.Symbol) -> String {
        switch symbol {
        case .breakdown: "chart.pie"
        case .biggest: "arrow.up"
        case .trip: "airplane"
        case .compare: "arrow.left.arrow.right"
        case .search: "magnifyingglass"
        case .trend: "chart.line.uptrend.xyaxis"
        case .category(let icon): CategoryStyle.symbol(forIonicon: icon)
        }
    }

    static func name(_ symbol: AskOpenQuestion.Symbol) -> String {
        switch symbol {
        case .trend: "chart.line.uptrend.xyaxis"
        case .cutBack: "scissors"
        case .unusual: "exclamationmark.circle"
        case .trips: "airplane"
        }
    }
}

/// A group heading with its words after it: "ASK ANYTHING · Penny looks into your entries".
struct AskGroupHeader: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 0) {
            Text(title).cardSectionHeader()
            if let detail {
                Text(" · \(detail)")
                    .font(.footnote)
                    .foregroundStyle(PennyColor.secondaryLabel)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// "Ask anything · Penny looks into your entries" (`iphone-ask-open-suggestions`).
private struct AskOpenSuggestionsSection: View {
    let questions: [AskOpenQuestion]
    let ledger: Ledger

    var body: some View {
        AskSuggestionsSection(
            title: "Ask anything", detail: "Penny looks into your entries", suggestions: [], ledger: ledger,
            open: questions)
    }
}

struct AskQuestionRow: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(PennyColor.tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(PennyColor.label)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(PennyColor.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Metrics.minTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.pennyPress)
    }
}

/// The fallback's note (`iphone-ask-unavailable`): why typed questions can't be used.
struct AskUnavailableNote: View {
    let availability: AskAvailability

    static func text(_ availability: AskAvailability) -> (title: String, message: String) {
        switch availability {
        case .unsupported:
            ("Typed questions need an iPhone or iPad with Apple Intelligence.", "Typing searches your activity.")
        case .downloading:
            (
                "Apple Intelligence is getting ready.",
                "Typed questions will work soon. Until then, typing searches your activity."
            )
        case .turnedOff, .available:
            (
                "Typed questions need Apple Intelligence.",
                "Turn it on in Settings › Apple Intelligence & Siri. Until then, typing turns Ask off and searches your activity."
            )
        }
    }

    var body: some View {
        let text = Self.text(availability)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.circle")
                .foregroundStyle(PennyColor.secondaryLabel)
                .accessibilityHidden(true)
            Text("\(Text(text.title).fontWeight(.semibold).foregroundStyle(PennyColor.label)) \(text.message)")
                .foregroundStyle(PennyColor.secondaryLabel)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask.unavailable")
    }
}

/// The answer card while Penny works (`iphone-ask-thinking`): the working line and placeholder
/// bars that sweep a soft copper gradient; still under Reduce Motion.
private struct AskWorkingCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    @State private var sweep = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label {
                Text(text).foregroundStyle(PennyColor.secondaryLabel)
            } icon: {
                Image(systemName: "sparkles").foregroundStyle(PennyColor.tint)
            }
            VStack(alignment: .leading, spacing: 12) {
                bar(height: 12).frame(maxWidth: .infinity).padding(.trailing, 40)
                bar(height: 12).frame(maxWidth: .infinity).padding(.trailing, 120)
            }
            bar(height: 30).frame(width: 154)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("ask.working")
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(Motion.Easing.linear.animation(.linger).speed(1 / 1.2).repeatForever(autoreverses: false)) {
                sweep = true
            }
        }
    }

    private func bar(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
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
                .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
            }
            .frame(height: height)
    }
}

/// An answer (`iphone-ask-breakdown`, `iphone-ask-answer`, `iphone-ask-empty`): the sentence,
/// the total and its scope, the breakdown or the entries, Show in Activity and the follow-ups.
private struct AskAnswerSections: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let answer: AskAnswer
    let sentence: String
    let text: AskText
    let ledger: Ledger
    let selects: Bool

    var body: some View {
        let currency = ledger.currency.rawValue
        let report = shell.report(ledger)
        Section {
            VStack(alignment: .leading, spacing: 0) {
                Text(Self.emphasized(sentence, amount: text.format.money(answer.total)))
                    .font(.title3)
                    .foregroundStyle(PennyColor.label)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ask.sentence")
                Text(MoneyFormat.amount(answer.total, currency: currency))
                    .font(.system(.largeTitle, design: .default).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(answer.isEmpty ? PennyColor.secondaryLabel : PennyColor.label)
                    .padding(.top, 14)
                    .accessibilityIdentifier("ask.total")
                Text(text.scopeLine(answer))
                    .font(.subheadline)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .accessibilityIdentifier("ask.scope")
                // An empty period is the sentence, $0.00 and its scope only (`iphone-ask-empty`).
                if !answer.isEmpty, answer.entries.isEmpty, !answer.rows.isEmpty {
                    AskBreakdown(answer: answer, report: report, currency: currency)
                        .padding(.top, 18)
                }
            }
            .padding(.vertical, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("ask.answer")
            // VoiceOver reads the sentence once, when the answer is complete (motion.md, MAZ-298).
            .onAppear { AccessibilityNotification.Announcement(sentence).post() }
        }
        if !answer.entries.isEmpty {
            Section {
                ForEach(answer.entries) { entry in
                    Button {
                        open(entry)
                    } label: {
                        EntryRow(entry: entry, report: report, currency: currency, showsDate: true)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
                    .listRowBackground(
                        selects && shell.activitySelection == entry.id ? PaletteToken.tintSoft.value.color : nil)
                }
            }
        }
        if !answer.isEmpty {
            Section {
                Button {
                    shell.showInActivity(answer)
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "list.bullet")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(PennyColor.tint)
                            .frame(width: 40, height: 40)
                            .background(PaletteToken.tintSoft.value.color, in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show in Activity").font(.headline).foregroundStyle(PennyColor.tintText)
                            Text(text.activityLine(answer)).font(.subheadline).foregroundStyle(
                                PennyColor.secondaryLabel)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(PennyColor.tertiaryLabel)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.pennyPress)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ask.showInActivity")
            }
        }
        let followUps = AskSuggestion.followUps(answer, text: text)
        if !followUps.isEmpty {
            Section {
                AskFollowUps(followUps: followUps, ledger: ledger)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            .listSectionSeparator(.hidden)
        }
    }

    private func open(_ entry: ReportEntry) {
        if selects, entry.source == .personal {
            shell.activitySelection = entry.id
        } else {
            shell.route.push(ActivityRoute.destination(entry))
        }
    }

    /// The sentence with its total in bold, where the sentence says it.
    static func emphasized(_ sentence: String, amount: String) -> AttributedString {
        var text = AttributedString(sentence)
        if let range = text.range(of: amount) { text[range].inlinePresentationIntent = .stronglyEmphasized }
        return text
    }
}

/// The breakdown chart: one bar per category or merchant, in its color, largest first; the bars
/// grow from zero together (`emphasized`), at full length under Reduce Motion.
private struct AskBreakdown: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The cards' bar column; the names take the rest.
    @ScaledMetric(relativeTo: .subheadline) private var barWidth: Double = 124
    let answer: AskAnswer
    let report: LedgerReport
    let currency: String
    @State private var grown = false

    var body: some View {
        let largest = max(answer.rows.map(\.amount).max() ?? 1, 1)
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
            ForEach(answer.rows) { row in
                let dimmed = answer.highlightedRowID.map { $0 != row.id } ?? false
                GridRow {
                    Text(row.name)
                        .foregroundStyle(dimmed ? PennyColor.secondaryLabel : PennyColor.label)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    GeometryReader { proxy in
                        let fraction = Double(row.amount) / Double(largest)
                        ZStack(alignment: .leading) {
                            Capsule().fill(PennyColor.fill)
                            Capsule()
                                .fill(color(row))
                                .frame(width: max(8, proxy.size.width * (grown || reduceMotion ? fraction : 0)))
                        }
                    }
                    .frame(width: barWidth, height: 10)
                    Text(MoneyFormat.amount(row.amount, currency: currency))
                        .monospacedDigit()
                        .fontWeight(dimmed ? .regular : .semibold)
                        .foregroundStyle(dimmed ? PennyColor.secondaryLabel : PennyColor.label)
                        .gridColumnAlignment(.trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(row.name), \(MoneyFormat.amount(row.amount, currency: currency)), \(row.percent)%"
                )
                .accessibilityIdentifier("ask.row.\(OverviewText.identifier(row.id))")
            }
        }
        .font(.subheadline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ask.breakdown")
        .onAppear {
            withAnimation(Motion.movement(.emphasized, reduceMotion: reduceMotion)) { grown = true }
        }
    }

    private func color(_ row: AskRow) -> Color {
        guard !row.color.isEmpty else { return PennyColor.tint }
        return EntryText.color(report.categories.first { $0.id == row.id }, id: row.id)
    }
}

/// The follow-up questions as chips (`iphone-ask-breakdown`, `iphone-ask-empty`).
struct AskFollowUps: View {
    @Environment(ShellModel.self) private var shell
    let followUps: [AskFollowUp]
    let ledger: Ledger

    init(followUps: [AskSuggestion], ledger: Ledger) {
        self.followUps = followUps.map { .quick($0) }
        self.ledger = ledger
    }

    init(followUps: [AskFollowUp], ledger: Ledger) {
        self.followUps = followUps
        self.ledger = ledger
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(followUps) { followUp in
                    Button {
                        switch followUp {
                        case .quick(let suggestion): shell.pickAsk(suggestion, ledger: ledger)
                        case .open(let question): shell.pickOpenAsk(question, ledger: ledger)
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "sparkles").foregroundStyle(PennyColor.tint).accessibilityHidden(true)
                            Text(followUp.title).foregroundStyle(PennyColor.label)
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: Metrics.minTouchTarget)
                        .background(PennyColor.fill, in: Capsule())
                    }
                    .buttonStyle(.pennyPress)
                    .accessibilityIdentifier("ask.followUp.\(followUp.id)")
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// I couldn't answer that (`iphone-ask-cant-answer`): what Penny can do, two questions it can
/// answer, and Search for the question's words, which turns Ask off.
private struct AskCannotAnswerSections: View {
    @Environment(ShellModel.self) private var shell
    @ScaledMetric(relativeTo: .title) private var tile: Double = 56
    let question: String
    let context: (ledger: AskLedger, format: AskFormat)
    let ledger: Ledger

    var body: some View {
        Section {
            VStack(spacing: 0) {
                Image(systemName: "sparkles")
                    .font(.system(size: tile * 0.42, weight: .regular))
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .frame(width: tile, height: tile)
                    .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: tile * 0.3, style: .continuous))
                    .accessibilityHidden(true)
                Text(AskText.cannotAnswerTitle)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(PennyColor.label)
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                Text(AskText.cannotAnswer(question))
                    .font(.body)
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ask.cannotAnswer")
        }
        let words = AskText.searchWords(question)
        AskSuggestionsSection(
            title: "Try instead", suggestions: AskSuggestion.instead(context.ledger, format: context.format),
            ledger: ledger,
            extra: (
                "Search for “\(words)”",
                {
                    shell.ask.turnOff(&shell.activityFilters, searching: words)
                }
            ))
    }
}

/// iPad: the detail column while Ask is on and no entry is chosen (`ipad-ask-breakdown`).
struct AskDetailPlaceholder: View {
    @ScaledMetric(relativeTo: .largeTitle) private var glyph: Double = 48

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: glyph, weight: .light))
                .foregroundStyle(PennyColor.tertiaryLabel)
                .accessibilityHidden(true)
            Text("No entry selected")
                .font(.title2.weight(.bold))
                .foregroundStyle(PennyColor.label)
            Text("Show in Activity lists the entries behind this answer.")
                .font(.body)
                .foregroundStyle(PennyColor.secondaryLabel)
        }
        .multilineTextAlignment(.center)
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ask.detail")
        // Inline, as the entry detail beside it: Activity's hidden title stays hidden (a large title
        // would show over the list column).
        .toolbarTitleDisplayModeInline()
    }
}

extension View {
    /// Ask's results sit close together, as on the `*-ask-*` cards; the list's own spacing otherwise.
    func askSectionSpacing(_ asking: Bool) -> some View {
        #if os(iOS)
            listSectionSpacing(asking ? .custom(12) : .default)
        #else
            self
        #endif
    }
}
