import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
    import UIKit
#endif

/// The household and trip receipt (MAZ-296, `iphone-household-receipt`, `ipad-household-receipt`,
/// `iphone-trip-receipt`, `ipad-trip-receipt` and their states): a till receipt of a household's
/// month (any month since it started, the current one first) or of a whole shared trip, made on
/// the device from what the page reads. iPhone: a sheet with the month and Receipt or Subtotals
/// above the paper, and Print, Save PDF and Excel below it. iPad: a form sheet with the paper on
/// the left and the period, the Subtotals page, the files and what's left out on the right.
///
/// Motion (docs/design/motion.md, the household and trip receipt): each time the receipt opens or
/// the month changes, the paper feeds out of the printer's slot (`emphasized`, standard easing):
/// it's revealed from the slot down, header first, with a straight bottom edge, so it looks printed
/// line by line. Then it tears off (the torn edge) and drops `nudge` and settles (`quick`).
/// Another month first pulls the old paper back up into the slot (`quick`, exit easing). Under Reduce Motion the receipt fades in (`quick`). Nothing waits for
/// the paper: the actions work throughout.
struct PrintedReceiptSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    let model: HouseholdModel

    @State private var month: MonthKey
    @State private var slip: PrintedReceiptPaper.Slip = .receipt
    @State private var subtotalsPage = false
    @State private var made: Made?
    @State private var failure: String?
    @State private var reads: [MonthKey: WireMonthRecap] = [:]
    /// The printing moment: how far the paper has fed out of the slot (0 none, 1 all that fits the
    /// stage), whether it has torn off, and its drop as it tears.
    @State private var feed: CGFloat = 1
    @State private var torn = true
    @State private var drop: CGFloat = 0
    /// Test captures only (`pennyReceiptFeedHold`): the feed stops here.
    @Environment(\.pennyReceiptFeedHold) private var feedHold
    @State private var fade: Double = 1
    @State private var stageHeight: CGFloat = 520
    @State private var printing = 0
    /// The files the exporter saves.
    @State private var exporting: PrintedReceiptFile?
    @State private var opens = 0
    @State private var completions = 0
    @State private var monthChanges = 0
    /// The light tick as the paper feeds (iPhone only; none under Reduce Motion).
    @State private var feedTicks = 0

    /// What was made for the period on screen.
    struct Made: Equatable {
        let period: MonthKey?
        let content: PrintedReceiptContent
        let csv: String
    }

    init(model: HouseholdModel, month: MonthKey) {
        self.model = model
        _month = State(initialValue: month)
    }

    private var isTrip: Bool { model.isTrip }
    private var content: PrintedReceiptContent? { made?.content }
    private var isEmpty: Bool { content?.isEmpty ?? true }
    private var isWide: Bool { sizeClass == .regular }
    private var name: String { model.household?.name ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            header
            if isWide {
                HStack(alignment: .top, spacing: 40) {
                    VStack(spacing: 0) {
                        slipPicker.padding(.horizontal, 8)
                        stage.padding(.top, 20)
                    }
                    .frame(width: 340)
                    ScrollView { sideColumn.padding(.bottom, 24) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .padding(.horizontal, 30)
                .padding(.top, 12)
            } else {
                HStack(spacing: 8) {
                    period
                    slipPicker
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                stage.padding(.top, 14)
                if isEmpty, made != nil {
                    emptyNote.padding(.top, 18).padding(.bottom, 8)
                }
                if slip == .subtotals, !isEmpty {
                    subtotalsToggle.padding(.horizontal, 16).padding(.top, 10)
                }
                actions.padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 8)
            }
        }
        .background(PennyColor.background.ignoresSafeArea())
        .presentationBackground(PennyColor.background)
        .presentationDragIndicator(isWide ? .hidden : .visible)
        .pennyHaptic(.openShare, trigger: opens)
        .pennyHaptic(.shareCompleted, trigger: completions)
        .pennyHaptic(.stepPeriod, trigger: monthChanges)
        .pennyHaptic(.printFeed, trigger: feedTicks)
        .task(id: month) { await make() }
        .fileExporter(
            isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
            document: exporting, contentType: exporting?.type ?? .pdf, defaultFilename: exporting?.name
        ) { result in
            if case .success = result { completions += 1 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("screen.householdReceipt")
    }

    // MARK: Header and controls

    private var header: some View {
        HStack {
            glassButton("xmark", label: "Close") { dismiss() }
                .accessibilityIdentifier("householdReceipt.close")
            Spacer()
            VStack(spacing: 1) {
                Text("Receipt").font(.headline).foregroundStyle(PennyColor.label).accessibilityAddTraits(.isHeader)
                Text(name).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            }
            Spacer()
            glassButton("square.and.arrow.up", label: "Share image") { shareImage() }
                .accessibilityIdentifier("householdReceipt.share")
                .disabled(isEmpty)
        }
        .padding(.horizontal, 14)
        .padding(.top, isWide ? 18 : 16)
    }

    private func glassButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(PennyColor.label)
                .frame(width: ControlSize.glassButton, height: ControlSize.glassButton)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .pennyGlass(in: Circle())
        .accessibilityLabel(label)
    }

    /// The months since the household started, newest first (never before 2000 or after this month).
    private var months: [MonthKey] {
        let current = MonthKey(shell.today)
        let started = model.household.map {
            MonthKey(CalendarDate(Date(timeIntervalSince1970: TimeInterval($0.createdAt) / 1000)))
        }
        var list: [MonthKey] = []
        var next: MonthKey? = current
        while let key = next, key >= (started ?? current), list.count < 1200 {
            list.append(key)
            next = key.shifted(by: -1)
        }
        if !list.contains(month) { list.append(month) }
        return list
    }

    @ViewBuilder private var period: some View {
        if isTrip {
            Label("Whole trip", systemImage: "airplane")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(PennyColor.secondaryLabel)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(PennyColor.fill, in: Capsule())
                .accessibilityIdentifier("householdReceipt.wholeTrip")
        } else {
            monthMenu {
                HStack(spacing: 6) {
                    Text(MonthPicker.title(month, long: true)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                }
                .font(.body.weight(.medium))
                .foregroundStyle(PennyColor.label)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .pennyGlass(in: Capsule())
            }
        }
    }

    private func monthMenu<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        let current = MonthKey(shell.today)
        return Menu {
            // Toggles, so the chosen month has its check and the current one says "This month" under it.
            ForEach(months, id: \.self) { key in
                Toggle(isOn: Binding(get: { key == month }, set: { if $0 { pick(key) } })) {
                    Text(MonthPicker.title(key, long: true))
                    if key == current { Text("This month") }
                }
            }
            if let started = months.last {
                Section {
                    Text("Since \(name) started in \(MonthPicker.title(started, long: true))")
                }
            }
        } label: {
            label()
        }
        .tint(PennyColor.label)
        .accessibilityLabel("Month")
        .accessibilityValue(MonthPicker.title(month, long: true))
        .accessibilityIdentifier("householdReceipt.month")
    }

    private var slipPicker: some View {
        Picker("Page", selection: $slip) {
            Text("Receipt").tag(PrintedReceiptPaper.Slip.receipt)
            Text("Subtotals").tag(PrintedReceiptPaper.Slip.subtotals)
        }
        .pickerStyle(.segmented)
        .controlSize(.large)
        .disabled(isEmpty)
        .accessibilityIdentifier("householdReceipt.slip")
    }

    private var subtotalsToggle: some View {
        Toggle(isOn: $subtotalsPage) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add to PDF and print").foregroundStyle(PennyColor.label)
                Text(
                    isWide
                        ? "By category and by person, as a second page"
                        : "As a second page. Sharing the image stays one receipt."
                )
                .font(.footnote)
                .foregroundStyle(PennyColor.secondaryLabel)
            }
        }
        .tint(PennyColor.tint)
        .disabled(isEmpty)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 62)
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("householdReceipt.subtotalsPage")
    }

    // MARK: The paper

    /// The printer's slot with the paper hanging from it, scrolling under it when it's long.
    private var stage: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: colorScheme == .dark
                            ? [Color(white: 0.29), Color(white: 0.16)] : [Color(white: 0.22), Color(white: 0.12)],
                        startPoint: .top, endPoint: .bottom)
                )
                .overlay { Capsule().fill(Color(white: 0.05)).frame(height: 3).padding(.horizontal, 12) }
                .frame(width: PrintedReceiptPaper.width + 28, height: 16)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                .zIndex(1)
                .accessibilityHidden(true)
            ScrollView {
                ZStack {
                    if let content {
                        PrintedReceiptPaper(
                            content: content, slip: isEmpty ? .receipt : slip, dimmed: colorScheme == .dark,
                            torn: torn
                        )
                        .id(slip)
                        .transition(.opacity.animation(Motion.Easing.standard.animation(.quick)))
                        .shadow(color: Color(red: 0.16, green: 0.12, blue: 0.08).opacity(0.16), radius: 11, y: 10)
                        // What has fed out so far: from the slot down, header first.
                        .mask(alignment: .top) {
                            Rectangle().frame(height: feed >= 1 ? nil : max(0, feed * stageHeight))
                        }
                        .offset(y: drop)
                        .opacity(fade)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(slip == .subtotals ? "Subtotals" : "Receipt")
                        .accessibilityValue(spoken(content))
                        .accessibilityIdentifier("householdReceipt.paper")
                    } else if let failure {
                        PennyStateView(
                            .error, title: "Couldn't print the receipt", message: failure, actionTitle: "Try again",
                            action: { Task { await make() } }
                        )
                        .accessibilityIdentifier("householdReceipt.failure")
                    } else {
                        ProgressView().padding(.top, 60)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.visible)
            .scrollDisabled(content == nil)
            .padding(.top, -8)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0), .init(color: .black, location: 0.92),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            )
            .onGeometryChange(for: CGFloat.self) {
                $0.size.height
            } action: {
                stageHeight = max(1, $0)
            }
        }
        .frame(maxHeight: isEmpty && made != nil && !isWide ? 470 : .infinity)
    }

    private func spoken(_ content: PrintedReceiptContent) -> String {
        if content.isEmpty { return "No shared expenses in \(content.emptyPeriod). Total \(content.total)." }
        if slip == .subtotals {
            let categories = content.categories.map { "\($0.name) \($0.amount)" }
            let people = content.people.map { "\($0.name) paid \($0.paid), share \($0.share), net \($0.net)" }
            return (categories + people + ["Total \(content.total)"]).joined(separator: ", ")
        }
        var parts = ["\(content.lines.count) items", "total \(content.total)"]
        parts += content.shares.map { "\($0.name)'s share \($0.amount)" }
        parts += content.settle.isEmpty ? ["nothing to settle"] : content.settle.map { "\($0.name) \($0.amount)" }
        return parts.joined(separator: ", ")
    }

    private var emptyNote: some View {
        VStack(spacing: 4) {
            Text("No shared expenses in \(content.map { Self.monthOnly($0.emptyPeriod) } ?? "")")
                .font(.headline)
                .foregroundStyle(PennyColor.label)
            Text(isTrip ? "Add an expense to print its receipt." : "Pick another month to print its receipt.")
                .font(.subheadline)
                .foregroundStyle(PennyColor.secondaryLabel)
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("householdReceipt.empty")
    }

    /// "June" from "June 2026".
    private static func monthOnly(_ period: String) -> String {
        period.split(separator: " ").first.map(String.init) ?? period
    }

    // MARK: Actions

    /// iPhone: Print, Save PDF and Excel under the paper.
    private var actions: some View {
        HStack(spacing: 8) {
            actionButton("Print", symbol: "printer", action: printReceipt)
                .accessibilityIdentifier("householdReceipt.print")
            actionButton("Save PDF", symbol: "doc.text", action: savePDF)
                .accessibilityIdentifier("householdReceipt.savePDF")
            actionButton("Excel", symbol: "tablecells", action: saveCSV)
                .accessibilityIdentifier("householdReceipt.excel")
        }
        .disabled(isEmpty)
    }

    private func actionButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(PennyColor.label)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 50)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .pennyGlass(in: Capsule())
    }

    /// iPad: the period, the Subtotals page, the receipt's files and the spreadsheet, then what's
    /// left out.
    private var sideColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Period")
            Group {
                if isTrip {
                    HStack {
                        Text("Whole trip").foregroundStyle(PennyColor.label)
                        Spacer()
                        Text(tripDates).foregroundStyle(PennyColor.secondaryLabel)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("householdReceipt.wholeTrip")
                } else {
                    HStack {
                        Text("Month").foregroundStyle(PennyColor.label)
                        Spacer()
                        monthMenu {
                            HStack(spacing: 6) {
                                Text(MonthPicker.title(month, long: true))
                                Image(systemName: "chevron.down").font(.footnote.weight(.semibold))
                            }
                            .foregroundStyle(PennyColor.secondaryLabel)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 52)
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            sectionTitle("Subtotals page")
            subtotalsToggle
            sectionTitle("Receipt")
            VStack(spacing: 0) {
                fileRow(
                    "Print…", detail: "AirPrint", symbol: "printer", action: printReceipt
                )
                .accessibilityIdentifier("householdReceipt.print")
                Divider().padding(.leading, 62)
                fileRow(
                    "Save PDF", detail: "\(content?.fileName ?? "receipt").pdf", symbol: "doc.text", action: savePDF
                )
                .accessibilityIdentifier("householdReceipt.savePDF")
                Divider().padding(.leading, 62)
                fileRow(
                    "Share image…", detail: "One long receipt, PNG", symbol: "square.and.arrow.up", action: shareImage
                )
                .accessibilityIdentifier("householdReceipt.shareImage")
            }
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            sectionTitle("Spreadsheet")
            fileRow(
                "Export for Excel",
                detail: "\(content?.fileName ?? "receipt").csv · every expense, who paid and each share",
                symbol: "tablecells", action: saveCSV
            )
            .accessibilityIdentifier("householdReceipt.excel")
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text(
                "Only shared expenses. Penny leaves out notes, receipt files, accounts and Only you entries, and makes the files on this \(Self.device)."
            )
            .font(.subheadline)
            .foregroundStyle(PennyColor.secondaryLabel)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            if isEmpty, made != nil {
                emptyNote.frame(maxWidth: .infinity).padding(.top, 24)
            }
        }
        .padding(.top, 8)
    }

    private var tripDates: String {
        guard let trip = model.household?.trip, let start = CalendarDate(trip.startDate),
            let end = CalendarDate(trip.endDate)
        else { return "" }
        return PrintedReceiptContent.range(start, end, locale: .current)
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.footnote)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.horizontal, 16)
            .padding(.top, 22)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }

    private func fileRow(
        _ title: String, detail: String, symbol: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(PennyColor.tint)
                    .frame(width: 32, height: 32)
                    .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(PennyColor.tint)
                    Text(detail).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isEmpty)
        .opacity(isEmpty ? 0.4 : 1)
    }

    private static var device: String {
        #if canImport(UIKit)
            UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
            "device"
        #endif
    }

    // MARK: Making the receipt

    private func pick(_ next: MonthKey) {
        guard next != month else { return }
        monthChanges += 1
        // The old paper slides back up into the slot, then the new month prints.
        if reduceMotion {
            withAnimation(Motion.Easing.standard.animation(.quick)) { fade = 0 }
            month = next
        } else {
            withAnimation(Motion.Easing.exit.animation(.quick)) {
                feed = 0
            } completion: {
                month = next
            }
        }
    }

    /// Reads the period (a month's recap, or the trip's expenses and its whole-trip reimbursements),
    /// makes the receipt and prints it.
    private func make() async {
        guard let household = model.household else { return }
        let requested = month
        failure = nil
        do {
            let input: HouseholdReceipt.Input
            if household.trip != nil {
                let trip = shell.trips.expenses(for: model.id)
                if trip?.loadedExpenses == nil { await trip?.refresh() }
                let settlement: WireTripSettlement
                if let loaded = model.tripSettlement {
                    settlement = loaded
                } else {
                    settlement = try await model.service.tripSettlement(householdId: model.id)
                }
                input = PrintedReceiptContent.input(
                    household: household, people: model.people, expenses: trip?.loadedExpenses ?? [],
                    reimbursements: settlement.reimbursements, month: nil)
            } else {
                let recap = try await recap(for: requested)
                guard requested == month else { return }
                input = PrintedReceiptContent.input(
                    household: household, people: model.people, expenses: recap.expenses,
                    reimbursements: recap.reimbursements, month: requested)
            }
            let receipt = try HouseholdReceipt(input)
            let csv = try HouseholdReceipt.csv(input)
            let modes = Dictionary(
                (model.expenses + (shell.trips.expenses(for: model.id)?.expenses ?? [])
                    + (reads[requested]?.expenses ?? []))
                    .map { ($0.id, $0.splitMode) }, uniquingKeysWith: { first, _ in first })
            let content = PrintedReceiptContent(
                receipt, household: household, members: input.members, modes: modes, printed: shell.now(),
                current: Set(model.people.current.map(\.userId)))
            let first = made == nil
            made = Made(period: household.trip == nil ? requested : nil, content: content, csv: csv)
            if first { opens += 1 }
            printPaper()
        } catch is CancellationError {
        } catch let error as APIError {
            if case .notFound = error {
                reads[requested] = WireMonthRecap(month: "\(requested)")
                await make()
            } else {
                failure = HouseholdFailure(error).message
            }
        } catch {
            failure = HouseholdFailure(error).message
        }
    }

    private func recap(for month: MonthKey) async throws -> WireMonthRecap {
        if let read = reads[month] { return read }
        if month == model.month, let recap = model.recap {
            reads[month] = recap
            return recap
        }
        let recap = try await model.service.monthRecap(householdId: model.id, month: month)
        reads[month] = recap
        return recap
    }

    /// The printing moment: the paper feeds out, then tears off, drops and settles. Under Reduce
    /// Motion it fades in.
    private func printPaper() {
        printing += 1
        if let feedHold {
            // A card capture of the moment halfway: fed this far, not torn yet.
            fade = 1
            torn = false
            drop = 0
            feed = feedHold
            return
        }
        if reduceMotion {
            feed = 1
            torn = true
            drop = 0
            fade = 0
            withAnimation(Motion.Easing.standard.animation(.quick)) { fade = 1 }
            return
        }
        let run = printing
        fade = 1
        if Self.ticksAsItFeeds { feedTicks += 1 }
        torn = false
        drop = 0
        feed = 0
        withAnimation(Motion.Easing.standard.animation(.emphasized)) {
            feed = 1
        } completion: {
            guard run == printing else { return }
            torn = true
            withAnimation(Motion.Easing.standard.animation(.quick)) {
                drop = Motion.Distance.nudge
            } completion: {
                guard run == printing else { return }
                withAnimation(Motion.Easing.standard.animation(.quick)) { drop = 0 }
            }
        }
    }

    // MARK: Files

    private func shareImage() {
        guard let content, !content.isEmpty, let image = PrintedReceiptRender.image(content) else { return }
        #if canImport(UIKit)
            opens += 1
            YearSharePresenter.share(image, title: content.fileName) { completed in
                if completed { completions += 1 }
            }
        #endif
    }

    private func savePDF() {
        guard let content, !content.isEmpty, let data = PrintedReceiptRender.pdf(content, subtotals: subtotalsPage)
        else {
            return
        }
        opens += 1
        exporting = PrintedReceiptFile(data: data, type: .pdf, name: content.fileName)
    }

    private func saveCSV() {
        guard let made, !made.content.isEmpty else { return }
        opens += 1
        exporting = PrintedReceiptFile(
            data: Data(made.csv.utf8), type: .commaSeparatedText, name: made.content.fileName)
    }

    private func printReceipt() {
        guard let content, !content.isEmpty,
            let data = PrintedReceiptRender.printPDF(content, subtotals: subtotalsPage)
        else { return }
        #if canImport(UIKit)
            opens += 1
            let info = UIPrintInfo.printInfo()
            info.outputType = .general
            info.jobName = content.fileName
            let controller = UIPrintInteractionController.shared
            controller.printInfo = info
            controller.printingItem = data
            controller.present(animated: true) { _, completed, _ in
                if completed { completions += 1 }
            }
        #endif
    }
}

/// A file the exporter saves: the receipt's PDF or its CSV.
struct PrintedReceiptFile: FileDocument {
    static let readableContentTypes: [UTType] = [.pdf, .commaSeparatedText]
    let data: Data
    let type: UTType
    let name: String

    init(data: Data, type: UTType, name: String) {
        self.data = data
        self.type = type
        self.name = name
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        type = configuration.contentType
        name = "receipt"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// The receipt button on a household's or shared trip's page (`*-household-receipt-button`,
/// `*-trip-receipt-button`): always there, in the navigation bar on iPhone and the toolbar on iPad.
struct PrintedReceiptButton: View {
    @Binding var showing: Bool

    var body: some View {
        Button("Print receipt", systemImage: "receipt") { showing = true }
            .neutralToolbarGlyph()
            .accessibilityIdentifier("household.receipt")
    }
}

extension PrintedReceiptSheet {
    /// The paper's feed plays a light tick on iPhone (MAZ-296, owner decision 2026-11-30); iPads
    /// mostly have no Taptic Engine. Under Reduce Motion there's no feed, so no tick, and the
    /// system's System Haptics switch turns it off with every other haptic.
    @MainActor static var ticksAsItFeeds: Bool {
        #if canImport(UIKit)
            UIDevice.current.userInterfaceIdiom == .phone
        #else
            false
        #endif
    }
}
