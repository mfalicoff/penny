import Charts
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Home (`home`, `home-dark`, `empty-home`, `offline`, `saved-toast` cards; `ipad-home` in a
/// regular width). It leads with **Left to spend** (recorded) and, as a separate line,
/// **Projected** (recorded plus every scheduled occurrence), then the expected income behind
/// that projection, the compact Follow your money card, Recent activity, and Explore your
/// month (calendar, categories, money flow). The month picker and the settings button are
/// system toolbar controls, so they are Liquid Glass on iOS 26.
///
/// Every number comes from `LedgerReport.month` (docs/ios/overview.md): Left to spend and the
/// flow use recorded entries only; projected income and scheduled previews are never shown as
/// Activity or spending. Shared household rows count once, at the viewer's share.
struct HomeView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: Double = 0
    /// The scroll view is taller than wide: an iPad in portrait (`ipad-home-portrait`).
    @State private var portrait = false
    /// The toolbar calendar is for a month with something in it; the empty Home has none.
    @State private var hasEntries = false

    var body: some View {
        WorkspaceContent { ledger in
            let report = shell.report(ledger)
            // Income dated after today counts toward Projected, not Left to spend (MAZ-136).
            let summary = report.month(shell.month, today: shell.today)
            let currency = ledger.currency.rawValue
            let dashboard = sizeClass == .regular && !typeSize.isAccessibilitySize && width >= 760
            // Last month's recap, during the first 7 days of a month, or in January last year's
            // review in its place (MAZ-292).
            let recapBanner = shell.recap.banner(today: shell.today, report: report)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    SyncBanner()
                    DemoBanner()
                    SharedProjectionNotice()
                    // The month's content slides in from the side its month comes from (MAZ-287); the
                    // month control in the bar doesn't move. The ZStack lets old and new overlap.
                    ZStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 20) {
                            if Self.isEmpty(ledger: ledger, report: report) {
                                if !dashboard { InboxHomeRow() }
                                EmptyHomeContent(currency: currency)
                            } else if dashboard {
                                RecapBanner(item: recapBanner)
                                HomeDashboard(
                                    report: report, summary: summary, currency: currency, width: width,
                                    portrait: portrait)
                            } else {
                                HomeHero(summary: summary, currency: currency)
                                // MAZ-291: what waits in the Inbox, under the hero (`iphone-home-inbox-badge`).
                                InboxHomeRow()
                                RecapBanner(item: recapBanner)
                                ExpectedIncomeCard(summary: summary, currency: currency, today: shell.today)
                                FlowSummaryCard(
                                    flow: MoneyFlow(summary, categories: report.categories), currency: currency)
                                RecentSection(report: report, summary: summary)
                                ExploreSection(report: report, summary: summary, currency: currency)
                            }
                        }
                        .id(shell.month)
                        .transition(
                            Motion.monthTransition(
                                earlier: shell.monthMovedEarlier, layoutDirection: layoutDirection,
                                reduceMotion: reduceMotion))
                    }
                }
                // The offline and couldn't-sync banners slide down `nudge` and fade in, and the page
                // makes room for them.
                .animation(Motion.animation(.standard, reduceMotion: reduceMotion), value: shell.workspace.sync)
                // The recap banner arriving or leaving: the content below makes room or moves up
                // (`standard`); at once under Reduce Motion, where the banner only fades.
                .animation(Motion.movement(.standard, reduceMotion: reduceMotion), value: recapBanner)
                // The tinted glow behind the hero (MAZ-180), dimmed on the empty Home as on its card.
                .heroGlow(opacity: Self.isEmpty(ledger: ledger, report: report) ? 0.6 : 1)
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, 24)
                .frame(maxWidth: dashboard ? 1200 : 720)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: Self.isEmpty(ledger: ledger, report: report), initial: true) { _, empty in
                hasEntries = !empty
            }
            .onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                width = $0.width
                portrait = $0.height > $0.width
            }
            .refreshable {
                await shell.workspace.reload()
                await shell.refreshShared()
            }
        }
        .background(PennyColor.background)
        // As on the cards, Home's bar has no title: the month leads it. The title still names
        // the page for VoiceOver and for Back on the pages above it.
        .navigationTitle("Home")
        .toolbarTitleDisplayModeInline()
        .toolbar(removing: .title)
        .toolbar {
            if sizeClass == .regular {
                // iPad (`ipad-home` card): the month between back and forward arrows and the
                // calendar after them, then search and the copper Add entry capsule. Settings is
                // in the sidebar's footer; in portrait, where the system hides the sidebar behind
                // its toggle, it is in the toolbar too (`ipad-home-portrait`).
                let leading = leadingPlacement
                ToolbarItem(placement: leading) { MonthStepButton(offset: -1) }
                ToolbarSpacer(.fixed, placement: leading)
                ToolbarItem(placement: leading) { MonthPicker(showsYear: true) }
                ToolbarSpacer(.fixed, placement: leading)
                ToolbarItem(placement: leading) { MonthStepButton(offset: 1) }
                if hasEntries {
                    ToolbarSpacer(.fixed, placement: leading)
                    ToolbarItem(placement: leading) { calendarButton }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        shell.openActivitySearch()
                    } label: {
                        Label("Search activity", systemImage: "magnifyingglass")
                    }
                    // The cards draw the bar's icons in the label color; copper is for Add entry.
                    .tint(PennyColor.label)
                    .accessibilityIdentifier("home.search")
                }
                if portrait {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            shell.route.sidebarSelection = .settings
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                        .tint(PennyColor.label)
                        .accessibilityIdentifier("home.settings")
                    }
                }
                ToolbarSpacer(.fixed, placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) { AddEntryCapsule().accessibilityIdentifier("home.add") }
            } else {
                ToolbarItem(placement: .navigation) { MonthPicker() }
                // The calendar and settings share the system's grouped glass capsule (approved,
                // MAZ-254).
                if hasEntries {
                    ToolbarItem(placement: .primaryAction) { calendarButton }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        shell.route.openSettings()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    // The cards draw the bar's icons in the label color; copper is for Add entry.
                    .tint(PennyColor.label)
                    .accessibilityIdentifier("home.settings")
                }
            }
        }
        .task(id: shell.month) { await shell.refreshShared() }
        .accessibilityIdentifier("screen.home")
    }

    /// Where the iPad bar puts the month group. In portrait the bar would center `.navigation`
    /// items; the card keeps them leading, after the sidebar toggle.
    private var leadingPlacement: ToolbarItemPlacement {
        #if os(iOS)
            portrait ? .topBarLeading : .navigation
        #else
            .navigation
        #endif
    }

    /// Opens the month calendar as a sheet over Home (`calendar` card, MAZ-254).
    private var calendarButton: some View {
        Button {
            shell.navigate { $0.openCalendar() }
        } label: {
            Label("Calendar", systemImage: "calendar")
        }
        // The cards draw the bar's icons in the label color; copper is for Add entry.
        .tint(PennyColor.label)
        .accessibilityIdentifier("home.calendar")
    }

    /// Nothing at all yet: no entries, no schedules and no shared rows.
    static func isEmpty(ledger: Ledger, report: LedgerReport) -> Bool {
        report.recorded.isEmpty && ledger.recurring.isEmpty
    }

    /// The Projected line under the hero.
    static func projectedLine(_ summary: MonthSummary, currency: String, pending: Int) -> String {
        let parts = projectedParts(summary, currency: currency, pending: pending)
        return parts.amount + parts.rest
    }

    /// The Projected line in two parts, so the amount is drawn bold as on the cards
    /// ("**$3,366.65** projected with expected pay").
    static func projectedParts(_ summary: MonthSummary, currency: String, pending: Int)
        -> (amount: String, rest: String)
    {
        let amount = MoneyFormat.signed(summary.projectedRemaining, meaning: .neutral, currency: currency)
        if pending > 0 { return (amount, " projected · as of last sync") }
        return (amount, summary.expectedIncome > 0 ? " projected with expected pay" : " projected")
    }

    /// What VoiceOver reads for the Projected line: what it includes, in words.
    static func projectedSpoken(_ summary: MonthSummary, currency: String) -> String {
        var text =
            "Projected remaining, \(MoneyFormat.spoken(summary.projectedRemaining, meaning: .neutral, currency: currency))"
        if summary.expectedIncome > 0 {
            text +=
                ", includes \(MoneyFormat.amount(summary.expectedIncome, currency: currency)) expected income not received yet"
        }
        if summary.scheduled.contains(where: { $0.kind != .income }) { text += ", and scheduled payments" }
        return text
    }
}

/// Left to spend (recorded) and Projected, two distinct lines.
struct HomeHero: View {
    @Environment(ShellModel.self) private var shell
    @Environment(AppearanceModel.self) private var appearance
    let summary: MonthSummary
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HeroAmount(
                "Left to spend", cents: summary.recordedRemaining, currency: currency,
                showsCents: appearance.showsCents
            ) {
                if summary.recordedRemaining < 0 {
                    Text(
                        "\(MoneyFormat.amount(-summary.recordedRemaining, currency: currency)) more went out than came in"
                    )
                    .fixedSize(horizontal: false, vertical: true)
                } else if summary.recorded == .zero {
                    Text("Nothing recorded this month yet.")
                }
            }
            .accessibilityIdentifier("home.hero")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(PennyColor.pending).frame(width: 8, height: 8).accessibilityHidden(true)
                let parts = HomeView.projectedParts(summary, currency: currency, pending: shell.workspace.sync.pending)
                let amount = Text(parts.amount).fontWeight(.semibold).monospacedDigit()
                    .foregroundStyle(PennyColor.label)
                Text("\(amount)\(parts.rest)")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(PennyFont.style(.subhead))
            .foregroundStyle(PennyColor.secondaryLabel)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HomeView.projectedSpoken(summary, currency: currency))
            .accessibilityIdentifier("home.projected")
        }
        .padding(.top, 8)
    }
}

/// Income a schedule expects this month and hasn't recorded: named explicitly, because it is
/// in Projected but not in Left to spend. Hidden when no income is expected.
struct ExpectedIncomeCard: View {
    let summary: MonthSummary
    let currency: String
    let today: CalendarDate

    var body: some View {
        // Scheduled income plus income dated after today (MAZ-136): the parts of `expectedIncome`.
        let expected = (summary.expected + summary.scheduled).filter { $0.kind == .income }
        if !expected.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Expected income").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    MoneyText(summary.expectedIncome, meaning: .pending, currency: currency)
                }
                ForEach(expected) { entry in
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("\(DayText.short(entry.date, today: today)) · expected")
                                .font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                        }
                        Spacer(minLength: 8)
                        MoneyText(
                            entry.share, meaning: .pending, currency: currency, style: .subheadline.weight(.semibold))
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Counted in Projected, not in Left to spend, until it's recorded.")
                    .font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .pennyCard()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.expectedIncome")
        }
    }
}

/// The compact "Follow your money" card: spent, invested and left as one bar and three
/// numbers. It opens the money flow page, which has the full chart and every value; its
/// Insights pill opens Insights (`home` card, MAZ-254).
struct FlowSummaryCard: View {
    let flow: MoneyFlow
    let currency: String

    var body: some View {
        NavigationLink(value: DetailRoute.moneyFlow) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 4) {
                    Text("Follow your money").font(.headline).foregroundStyle(PennyColor.label)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                        .foregroundStyle(PennyColor.tertiaryLabel)
                    Spacer(minLength: 8)
                    // Keeps the pill's place, so the title is centered on it; the pill itself is
                    // its own button over the card.
                    InsightsPill.Label().hidden()
                }
                if flow.isEmpty {
                    Text("Nothing recorded this month yet.")
                        .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                } else {
                    FlowBar(segments: [
                        (flow.expense, PennyColor.label.opacity(0.75)), (flow.investment, PennyColor.invest),
                        (flow.remaining, PennyColor.income),
                    ])
                    // The cards' one-line legend under the bar, so the totals never compete with
                    // the hero; it stacks only when the line doesn't fit (large text).
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) { legend }
                        VStack(alignment: .leading, spacing: 6) { legend }
                    }
                    .font(.footnote)
                }
            }
            .pennyCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Follow your money")
        .accessibilityValue(OverviewText.flowSummary(flow, currency: currency))
        .accessibilityHint("Shows where your money went")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("home.flow")
        .overlay(alignment: .topTrailing) {
            InsightsPill().padding(18)
        }
    }

    @ViewBuilder
    private var legend: some View {
        LegendItem(
            title: "Spent", amount: MoneyFormat.whole(flow.expense, currency: currency), dot: Self.spentColor,
            value: flow.expense)
        LegendItem(
            title: "Invested", amount: MoneyFormat.whole(flow.investment, currency: currency), dot: PennyColor.invest,
            value: flow.investment)
        if flow.gap > 0 {
            LegendItem(
                title: "Over", amount: MoneyFormat.whole(flow.gap, currency: currency), dot: Self.spentColor,
                value: flow.gap)
        } else {
            LegendItem(
                title: "Left", amount: MoneyFormat.whole(flow.remaining, currency: currency), dot: PennyColor.income,
                value: flow.remaining)
        }
    }

    /// Spending's gray, the same as its band in the bar.
    static let spentColor = PennyColor.label.opacity(0.75)
}

/// The Follow your money card's "Insights" pill (`home` card, MAZ-254): a copper pie and the
/// word on the neutral fill. It opens Insights, Home's spending by category.
struct InsightsPill: View {
    var body: some View {
        NavigationLink(value: DetailRoute.insights) {
            Label()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Insights")
        .accessibilityHint("Shows spending by category")
        .accessibilityIdentifier("home.insights")
    }

    /// The pill itself: 32 points tall, with a 44-point tap area.
    struct Label: View {
        @ScaledMetric(relativeTo: .subheadline) private var height = 32.0

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "chart.pie").font(.footnote.weight(.semibold))
                    .foregroundStyle(PennyColor.tint)
                Text("Insights").font(.subheadline.weight(.semibold)).foregroundStyle(PennyColor.label)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: height)
            .background(PennyColor.fill, in: Capsule())
            .contentShape(Rectangle().inset(by: -6))
        }
    }
}

/// One item of a dot legend (the cards' `.legend`): a meaning-colored dot, the name in the
/// secondary label color and the amount in the label color, semibold. The dot is decoration;
/// the name says what the amount is.
struct LegendItem: View {
    let title: String
    let amount: String
    let dot: Color
    /// The amount's value, so a total counts to its new value (MAZ-287).
    var value: Int64 = 0

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(title).foregroundStyle(PennyColor.secondaryLabel)
            Text(amount).fontWeight(.semibold).monospacedDigit().foregroundStyle(PennyColor.label)
                .pennyCounting(Double(value))
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

/// A proportional bar; meaning is also given in text next to it, never by color alone.
struct FlowBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let segments: [(Int64, Color)]

    var body: some View {
        let total = max(1, segments.reduce(0) { $0 + max(0, $1.0) })
        GeometryReader { proxy in
            HStack(spacing: 3) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    if segment.0 > 0 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(segment.1)
                            .frame(width: max(4, proxy.size.width * Double(segment.0) / Double(total)))
                    }
                }
            }
        }
        .frame(height: 12)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        // The segments move to their new widths together (`emphasized`), at once under Reduce Motion.
        .animation(Motion.movement(.emphasized, reduceMotion: reduceMotion), value: segments.map(\.0))
        .accessibilityHidden(true)
    }
}

/// Recent activity of the month: recorded entries only (never a preview), newest first, with
/// "See all" opening Activity. A row opens the entry.
struct RecentSection: View {
    @Environment(ShellModel.self) private var shell
    let report: LedgerReport
    let summary: MonthSummary

    var body: some View {
        let entries = Self.recent(summary)
        VStack(alignment: .leading, spacing: 8) {
            OverviewHeader(title: "Recent") {
                Button("See all") { shell.route.select(.activity) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PennyColor.tintText)
                    .frame(minHeight: Metrics.minTouchTarget)
                    .accessibilityLabel("See all activity")
            }
            // The entry the save toast is about is tinted in its category color while the toast
            // shows (`iphone-saved-toast`, MAZ-257).
            EntryList(
                entries: entries, report: report, currency: report.ledger.currency.rawValue,
                empty: "Nothing this month yet. New entries show up here.",
                highlighted: shell.toast?.summary.entryId)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.recent")
    }

    /// The five newest recorded entries of the month.
    static func recent(_ summary: MonthSummary) -> [ReportEntry] {
        Array(summary.recordedEntries.sorted(by: ReportEntry.chronological).prefix(5))
    }
}

/// "Explore your month" on iPhone (`home-explore` card): the calendar (a sheet over Home),
/// spending by category and the money flow (pages of the Home stack), each with a one-line
/// preview of what it holds. The iPad dashboard has no Explore list (`ipad-home`, MAZ-254).
struct ExploreSection: View {
    @Environment(ShellModel.self) private var shell
    let report: LedgerReport
    let summary: MonthSummary
    let currency: String

    var body: some View {
        let calendar = CalendarMonth(summary)
        let breakdown = CategoryBreakdown(summary)
        let flow = MoneyFlow(summary, categories: report.categories)
        VStack(alignment: .leading, spacing: 8) {
            OverviewHeader("Explore your month")
            VStack(spacing: 0) {
                Button {
                    shell.navigate { $0.openCalendar() }
                } label: {
                    row("Calendar", "calendar", Self.calendarLine(calendar))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home.exploreCalendar")
                Divider().padding(.leading, 64)
                NavigationLink(value: DetailRoute.insights) {
                    row("Spending by category", "chart.pie", Self.categoriesLine(breakdown, currency: currency))
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home.exploreInsights")
                Divider().padding(.leading, 64)
                NavigationLink(value: DetailRoute.moneyFlow) {
                    row(
                        "Money flow", "wallet.bifold",
                        flow.isEmpty
                            ? "Nothing recorded yet"
                            : "Came in \(OverviewText.money(flow.income, currency)) · went out \(OverviewText.money(flow.outflow, currency))"
                    )
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("home.exploreMoneyFlow")
            }
            .background(
                PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.explore")
    }

    static func calendarLine(_ calendar: CalendarMonth) -> String {
        let recorded = calendar.days.filter { $0.recordedCount > 0 }.count
        let scheduled = calendar.days.reduce(0) { $0 + $1.scheduledCount }
        var parts = [recorded == 1 ? "1 day with entries" : "\(recorded) days with entries"]
        if scheduled > 0 { parts.append("\(scheduled) expected or scheduled") }
        return parts.joined(separator: " · ")
    }

    static func categoriesLine(_ breakdown: CategoryBreakdown, currency: String) -> String {
        guard let top = breakdown.rows.first else { return "No spending yet" }
        return "Mostly \(top.category.name) · \(top.percent)"
    }

    /// A row as on the card: a copper tile, the title over its preview, and a chevron.
    private func row(_ title: String, _ symbol: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: symbol, color: PennyColor.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(PennyColor.label)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: max(ControlSize.row, 60))
        .contentShape(Rectangle())
    }
}

/// The month in the toolbar: the current month and the eleven before it. As on the cards it is
/// "November ⌄" in the label color (copper is for actions); `showsYear` gives iPad Home's
/// "November 2026 ⌄".
struct MonthPicker: View {
    @Environment(ShellModel.self) private var shell
    var showsYear = false

    var body: some View {
        @Bindable var shell = shell
        MonthMenu(
            month: $shell.month, months: Self.months(through: MonthKey(shell.today)), showsYear: showsYear
        )
        .accessibilityIdentifier("home.month")
    }

    static func months(through last: MonthKey) -> [MonthKey] {
        (0..<12).compactMap { last.shifted(by: -$0) }
    }

    /// The month before or after `month` that the picker offers, or nil at either end.
    static func step(_ month: MonthKey, by offset: Int, through last: MonthKey) -> MonthKey? {
        guard let next = month.shifted(by: offset), months(through: last).contains(next) else { return nil }
        return next
    }
}

/// The month pill and its menu, as Home and a household's page both draw it: "November ⌄" in the
/// label color, the months listed with their year.
struct MonthMenu: View {
    @Binding var month: MonthKey
    let months: [MonthKey]
    var showsYear = false

    var body: some View {
        Menu {
            Picker("Month", selection: $month) {
                ForEach(months, id: \.self) { month in
                    Text(MonthPicker.title(month, long: true)).tag(month)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(MonthPicker.title(month, long: showsYear))
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(PennyColor.label)
        }
        .tint(PennyColor.label)
        .accessibilityLabel("Month, \(MonthPicker.title(month, long: true))")
    }
}

/// iPad Home's back and forward arrows around the month (`ipad-home` card). They move within
/// the months the picker offers, and are disabled at either end.
struct MonthStepButton: View {
    @Environment(ShellModel.self) private var shell
    let offset: Int

    var body: some View {
        let next = MonthPicker.step(shell.month, by: offset, through: MonthKey(shell.today))
        Button {
            if let next { shell.month = next }
        } label: {
            Label(
                offset < 0 ? "Previous month" : "Next month",
                systemImage: offset < 0 ? "chevron.backward" : "chevron.forward")
        }
        .tint(PennyColor.label)
        .disabled(next == nil)
        .accessibilityIdentifier(offset < 0 ? "home.previousMonth" : "home.nextMonth")
    }
}

extension MonthPicker {

    static func title(_ month: MonthKey, long: Bool) -> String {
        var parts = DateComponents()
        parts.year = month.year
        parts.month = month.month
        parts.day = 1
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return month.description }
        return date.formatted(long ? .dateTime.month(.wide).year() : .dateTime.month(.wide))
    }
}

/// The empty Home (`empty-home` card): $0, how to start, and the demo.
struct EmptyHomeContent: View {
    @Environment(ShellModel.self) private var shell
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            // A dimmed "$0", with no cents: nothing is in the month yet.
            HeroAmount("Left to spend", cents: 0, currency: currency, dimmed: true) {
                Text("Your month fills in as you add entries.")
            }
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: 4) {
                Text("Add your first entry").font(.title3.weight(.bold)).accessibilityAddTraits(.isHeader)
                Text("Start with what came in this month, then what went out.")
                    .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                EmptyHomeKinds()
                    .padding(.top, 14)
            }
            .pennyCard()
            if let startDemo = shell.startDemo {
                Button(action: startDemo) {
                    HStack(spacing: 12) {
                        Image(systemName: "play.fill").font(.title3).foregroundStyle(PennyColor.tint)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Try with sample data").font(.headline).foregroundStyle(PennyColor.label)
                            Text("Explore first. Nothing is saved.")
                                .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                        }
                        Spacer()
                        Image(systemName: "chevron.forward").foregroundStyle(PennyColor.tertiaryLabel)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pennyCard()
                .accessibilityIdentifier("emptyHome.demo")
            }
            VStack(alignment: .leading, spacing: 8) {
                OverviewHeader("Recent")
                // The card's empty list: a centered list icon and one line, with no surface.
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet").font(.title).foregroundStyle(PennyColor.tertiaryLabel)
                        .accessibilityHidden(true)
                    Text("Nothing yet. New entries show up here.")
                        .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
        .accessibilityIdentifier("home.empty")
    }
}

/// The empty Home's Income, Expense and Invest tiles: each opens Add entry on that kind. Three
/// in a row, as on the card; stacked at accessibility text sizes.
struct EmptyHomeKinds: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout =
            typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(alignment: .top, spacing: 10))
        layout {
            tile(.income, "Income", "Pay, refunds", "arrow.down", PennyColor.income, .white)
                .accessibilityIdentifier("emptyHome.income")
            tile(.expense, "Expense", "Spending", "arrow.up", PennyColor.label, PennyColor.surface)
                .accessibilityIdentifier("emptyHome.expense")
            tile(.investment, "Invest", "Contributions", "chart.line.uptrend.xyaxis", PennyColor.invest, .white)
                .accessibilityIdentifier("emptyHome.invest")
        }
    }

    private func tile(
        _ kind: EntryKind, _ title: String, _ detail: String, _ symbol: String, _ color: Color, _ glyph: Color
    ) -> some View {
        Button {
            shell.openAddEntry(kind: kind)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                CategoryIcon(symbol: symbol, color: color, glyph: glyph, size: 34)
                    .padding(.bottom, 10)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(PennyColor.label)
                Text(detail).font(.caption.weight(.medium)).foregroundStyle(PennyColor.secondaryLabel)
                    .padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // On the solid start card the tiles take the page color, so each reads as its own button.
            .background(PennyColor.background, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Add \(title.lowercased())")
        .accessibilityValue(detail)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - iPad

/// Home in a wide regular width (`ipad-home`, adapted from the `desktop` reference): the hero
/// with Income, Spent and Invested beside Coming up, then the full money flow beside daily
/// spending. As on the card there is no Explore list or Recent under it (MAZ-254): the calendar
/// is in the toolbar, Insights in the sidebar, and the money flow opens from its panel's header.
/// In portrait (`ipad-home-portrait`) the panels stack in one column, with daily spending beside
/// spending by category at the end.
struct HomeDashboard: View {
    @Environment(ShellModel.self) private var shell
    let report: LedgerReport
    let summary: MonthSummary
    let currency: String
    /// The scroll view's width, for the side column.
    let width: Double
    /// An iPad in portrait (`ipad-home-portrait`): the panels in one column.
    var portrait = false
    @State private var focused: String?

    var body: some View {
        let flow = MoneyFlow(summary, categories: report.categories)
        let side = Self.sideWidth(width)
        VStack(alignment: .leading, spacing: 20) {
            if portrait {
                // `ipad-home-portrait`: one column of the hero, Coming up and the money flow, then
                // daily spending beside spending by category.
                hero
                comingUp
                flowPanel(flow)
                // The two panels share the taller one's height, as on the card.
                HStack(alignment: .top, spacing: 16) {
                    DailySpendingPanel(summary: summary, currency: currency, today: shell.today)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    CategoryPanel(breakdown: CategoryBreakdown(summary), currency: currency)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(alignment: .top, spacing: 20) {
                    hero.frame(maxWidth: .infinity, alignment: .leading)
                    comingUp.frame(width: side)
                }
                // Daily spending as tall as the money flow beside it, as on the card.
                HStack(alignment: .top, spacing: 20) {
                    flowPanel(flow).frame(maxWidth: .infinity, maxHeight: .infinity)
                    DailySpendingPanel(summary: summary, currency: currency, today: shell.today)
                        .frame(width: side)
                        .frame(maxHeight: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: shell.month) { focused = nil }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 16) {
            HomeHero(summary: summary, currency: currency)
            KindTotalsRow(totals: summary.recorded, currency: currency)
        }
    }

    private var comingUp: some View {
        ComingUpPanel(summary: summary, categories: report.categories, currency: currency, today: shell.today)
    }

    /// Follow your money: the header opens the money flow page; under the chart, the focus card
    /// and "Show as a table" (MAZ-224).
    private func flowPanel(_ flow: MoneyFlow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // The card's header: the title, and the focus hint with a chevron that opens
            // the money flow page (no separate Details link).
            NavigationLink(value: DetailRoute.moneyFlow) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { flowHeader(flow) }
                    VStack(alignment: .leading, spacing: 4) { flowHeader(flow) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Follow your money")
            .accessibilityHint("Shows the money flow page")
            .accessibilityAddTraits([.isButton, .isHeader])
            .accessibilityIdentifier("home.flow")
            if flow.isEmpty {
                Text("Nothing recorded this month yet.")
                    .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            } else {
                SankeyChart(flow: flow, currency: currency, focused: $focused, showsColumnHeaders: false)
                if let id = focused, let node = flow.node(id: id) {
                    FlowFocusCard(node: node, flow: flow, report: report, currency: currency) { focused = nil }
                }
                FlowTable(flow: flow, summary: summary, currency: currency, focused: $focused, chevronWhenClosed: false)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .pennyCard()
    }

    @ViewBuilder
    private func flowHeader(_ flow: MoneyFlow) -> some View {
        Text("Follow your money").font(.headline).foregroundStyle(PennyColor.label)
        Spacer(minLength: 0)
        HStack(spacing: 4) {
            if !flow.isEmpty {
                Text("Select a band or label to focus it, again to clear")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                .foregroundStyle(PennyColor.tertiaryLabel)
        }
        .font(.footnote)
        .foregroundStyle(PennyColor.secondaryLabel)
    }

    /// The side column (Coming up, daily spending): the card's third column, 1 of 3.15 parts
    /// of the content beside the hero's 2.15, so Income, Spent and Invested fit on one line
    /// under the hero. Never narrower than 260pt, so a row's title and amount still fit.
    static func sideWidth(_ width: Double) -> Double {
        let content = min(max(0, width - 2 * Metrics.gutter), 1200)
        return max(260, ((content - 20) / 3.15).rounded())
    }
}

/// Income, Spent · your share and Invested (recorded), each named in text.
struct KindTotalsRow: View {
    let totals: KindTotals
    let currency: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { items }
            VStack(alignment: .leading, spacing: 6) { items }
        }
        .font(.subheadline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.totals")
    }

    @ViewBuilder
    private var items: some View {
        LegendItem(
            title: "Income", amount: MoneyFormat.amount(totals.income, currency: currency), dot: PennyColor.income)
        LegendItem(
            title: "Spent · your share", amount: MoneyFormat.amount(totals.expense, currency: currency),
            dot: FlowSummaryCard.spentColor)
        LegendItem(
            title: "Invested", amount: MoneyFormat.amount(totals.investment, currency: currency), dot: PennyColor.invest
        )
    }
}

/// Everything in Projected that is not in Left to spend yet, soonest first: income dated after
/// today (MAZ-136) and the month's scheduled occurrences (recurring rules, personal and shared),
/// the iPad's counterpart of the iPhone's Expected income card. A preview dated before today
/// (not materialized yet: offline, or a shared rule the server hasn't recorded) still counts
/// in Projected, so it is listed too; the panel never hides money Projected counts.
struct ComingUpPanel: View {
    let summary: MonthSummary
    let categories: [LedgerCategory]
    let currency: String
    let today: CalendarDate

    static let limit = 6

    /// `summary.expected` and `summary.scheduled`, oldest date first, then id.
    static func rows(_ summary: MonthSummary) -> [ReportEntry] {
        (summary.expected + summary.scheduled).sorted {
            $0.date != $1.date ? $0.date < $1.date : $0.id.utf16.lexicographicallyPrecedes($1.id.utf16)
        }
    }

    /// "Nov 15 · expected" for income, "Nov 18" for a scheduled payment, as on the card: the
    /// panel's "Recurring" says the rest, and VoiceOver hears each amount as expected.
    static func detail(_ entry: ReportEntry, today: CalendarDate) -> String {
        let day = DayText.short(entry.date, today: today)
        return entry.kind == .income ? "\(day) · expected" : day
    }

    /// The rows past `limit`, in words with their net, so nothing counted is out of sight.
    static func more(_ rows: [ReportEntry], currency: String) -> String? {
        let hidden = rows.dropFirst(limit)
        guard !hidden.isEmpty else { return nil }
        let net = hidden.reduce(Int64(0)) { $0 + ($1.kind == .income ? $1.share : -$1.share) }
        return "\(hidden.count) more · \(MoneyFormat.signed(net, meaning: .neutral, currency: currency))"
    }

    var body: some View {
        let rows = Self.rows(summary)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Coming up").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Recurring").font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
            }
            if rows.isEmpty {
                Text("Nothing expected or scheduled this month.")
                    .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            }
            ForEach(rows.prefix(Self.limit)) { entry in
                let category = categories.first { $0.id == entry.categoryId }
                HStack(spacing: 12) {
                    CategoryIcon(
                        symbol: EntryText.tileSymbol(entry.kind, category: category),
                        color: EntryText.tileColor(entry.kind, category: category, id: entry.categoryId), size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(Self.detail(entry, today: today))
                            .font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    }
                    Spacer(minLength: 8)
                    // Signed in its kind's color, as on the card; the detail line and the spoken
                    // amount say it hasn't happened yet.
                    let meaning = Self.meaning(entry)
                    Text(MoneyFormat.signed(entry.share, meaning: meaning, currency: currency))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(meaning.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .accessibilityLabel(MoneyFormat.spoken(entry.share, meaning: .pending, currency: currency))
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
            if let more = Self.more(rows, currency: currency) {
                Text(more).font(.footnote).monospacedDigit().foregroundStyle(PennyColor.secondaryLabel)
            }
        }
        .pennyCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.comingUp")
    }

    /// A row's amount takes its kind's sign and color (green "+$2,250.00", "−$65.00" in the
    /// label color, indigo for a contribution), not the amber of pending.
    static func meaning(_ entry: ReportEntry) -> MoneyMeaning {
        switch entry.kind {
        case .expense: .expense
        case .income: .income
        case .investment: .investment
        }
    }
}

/// Recorded spending per day as bars, with the daily average in text (and for VoiceOver).
struct DailySpendingPanel: View {
    let summary: MonthSummary
    let currency: String
    let today: CalendarDate

    var body: some View {
        let calendar = CalendarMonth(summary)
        let average = calendar.averageDailySpending(today: today)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Daily spending").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if let average {
                    Text("Avg \(MoneyFormat.amount(average, currency: currency))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(PennyColor.secondaryLabel)
                }
            }
            // The scale's top in dollars: the biggest day, or 1 when nothing was spent yet.
            let scale = Double(MoneyFormat.scale(currency))
            let top = max(Double(calendar.days.map(\.spent).max() ?? 0) / scale, 1)
            let last = calendar.days.count
            Chart(calendar.days) { day in
                let tone = Self.tone(day.spent, date: day.date, today: today, average: average)
                // Days still to come are a short stub, as on the card.
                let height = tone == .future ? top * 0.015 : Double(day.spent) / scale
                BarMark(x: .value("Day", day.date.day), y: .value("Spent", height))
                    .foregroundStyle(tone.color)
                    .accessibilityLabel(DayText.date(day.date).formatted(.dateTime.month(.wide).day()))
                    .accessibilityValue(MoneyFormat.amount(day.spent, currency: currency))
            }
            .chartYAxis(.hidden)
            .chartYScale(domain: 0...top)
            // "Nov 1", "15" and the last day, without grid lines, as on the cards.
            .chartXAxis {
                AxisMarks(values: [1, 15, last]) { value in
                    if let day = value.as(Int.self) {
                        AxisValueLabel(anchor: day == 1 ? .topLeading : day == last ? .topTrailing : .top) {
                            if day == 1, let first = calendar.days.first {
                                Text(DayText.date(first.date).formatted(.dateTime.month(.abbreviated).day()))
                            } else {
                                Text("\(day)")
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 140, idealHeight: 140, maxHeight: 480)
            // Bars grow or shrink to their new heights.
            .pennyChartMotion(calendar.days.map(\.spent))
        }
        // As tall as the panel beside it on the dashboard, the bars growing with it.
        .frame(maxHeight: .infinity, alignment: .top)
        .pennyCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.dailySpending")
    }

    /// A day's bar on the cards: copper for a day well over the average (more than twice it),
    /// copper at 30% for the other days so far, and the neutral fill for days still to come.
    enum Tone: Equatable {
        case high, normal, future

        var color: Color {
            switch self {
            case .high: PennyColor.tint
            case .normal: PennyColor.tint.opacity(0.3)
            case .future: PennyColor.fill
            }
        }
    }

    static func tone(_ spent: Int64, date: CalendarDate, today: CalendarDate, average: Int64?) -> Tone {
        if date > today { return .future }
        guard let average, average > 0 else { return .normal }
        return spent > 2 * average ? .high : .normal
    }
}

/// Recorded spending by category at your share, largest first, each with a bar of its share
/// (`ipad-home-portrait`, beside daily spending). Each row opens that category's entries for
/// the month, as in Insights; past `limit` rows, the rest are named in one line.
struct CategoryPanel: View {
    let breakdown: CategoryBreakdown
    let currency: String

    static let limit = 6

    /// The rows past `limit` in words with their total, so nothing counted is out of sight.
    static func more(_ breakdown: CategoryBreakdown, currency: String) -> String? {
        let hidden = breakdown.rows.dropFirst(limit)
        guard !hidden.isEmpty else { return nil }
        let total = hidden.reduce(Int64(0)) { $0 + $1.amount }
        return "\(hidden.count) more · \(MoneyFormat.amount(total, currency: currency))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("By category").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("Your share").font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
            }
            if breakdown.isEmpty {
                Text("No spending yet.").font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            }
            ForEach(breakdown.rows.prefix(Self.limit)) { row in
                NavigationLink(
                    value: DetailRoute.categorySpending(categoryIds: [row.category.id], title: row.category.name)
                ) {
                    HStack(spacing: 12) {
                        CategoryIcon(
                            symbol: CategoryStyle.symbol(forIonicon: row.category.icon),
                            color: PennyColor.category(row.category.paletteColor), size: 30)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.category.name).font(.subheadline.weight(.semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            GeometryReader { proxy in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(PennyColor.fill)
                                    Capsule().fill(PennyColor.category(row.category.paletteColor))
                                        .frame(width: max(4, proxy.size.width * row.fraction))
                                }
                            }
                            .frame(height: 6)
                        }
                        Spacer(minLength: 8)
                        Text(MoneyFormat.amount(row.amount, currency: currency))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .fixedSize()
                    }
                    .foregroundStyle(PennyColor.label)
                    .frame(minHeight: Metrics.minTouchTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "\(row.category.name), \(MoneyFormat.amount(row.amount, currency: currency)), \(row.percent) of spending"
                )
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("home.category.\(OverviewText.identifier(row.category.id))")
            }
            if let more = Self.more(breakdown, currency: currency) {
                Text(more).font(.footnote).monospacedDigit().foregroundStyle(PennyColor.secondaryLabel)
            }
        }
        // Bars move to their new lengths and the list reorders.
        .pennyChartMotion(breakdown.rows.map { [$0.category.id: $0.amount] })
        .frame(maxHeight: .infinity, alignment: .top)
        .pennyCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.byCategory")
    }
}
