import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI
import UniformTypeIdentifiers

/// "Receipt, repeat, trip" (`iphone-capture-details`, `iphone-capture-repeat`,
/// `ipad-capture-details`): attach a receipt (a photo, a file or an emailed one from the Inbox),
/// make the purchase repeat, pick one of your own trips, and add a note.
struct PurchaseDetailsPage: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Bindable var pages: PurchasePagesModel
    let ledger: Ledger
    let title: String
    let date: CalendarDate
    let subtitle: String
    let twoColumn: Bool
    let done: () -> Void
    @State private var picker: ReceiptPickerKind?
    @State private var choosingFromInbox = false
    @State private var previewing: ReceiptPreviewRequest?
    @State private var dropTargeted = false
    @FocusState private var noteFocused: Bool

    private var item: WirePurchaseInboxItem { pages.item }
    private var home: String { ledger.currency.rawValue }
    private var trips: [Trip] { ledger.trips.filter { $0.sharedHouseholdId == nil } }
    private var sharedTrips: [WireHousehold] { shell.households.households.filter { $0.trip != nil } }

    var body: some View {
        ScrollView {
            Group {
                if twoColumn {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 18) {
                            receipt
                            if offersInbox { inboxList }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        VStack(alignment: .leading, spacing: 18) {
                            repeats; trip; noteField
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        receipt; repeats; trip; noteField
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.25), value: pages.frequency)
            .animation(.snappy(duration: 0.25), value: pages.receipt)
            // A tap outside the note closes the keyboard.
            .contentShape(Rectangle())
            .onTapGesture { noteFocused = false }
        }
        .background(PennyColor.background)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Receipt, repeat, trip")
        .navigationSubtitle(subtitle)
        .toolbarTitleDisplayModeInline()
        .navigationBarBackButtonHidden(twoColumn)
        .toolbar {
            if twoColumn {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.left") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("purchaseDetails.back")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { done() }
                    .buttonStyle(.borderedProminent)
                    .tint(PennyColor.tint)
                    .disabled(pages.upload?.isBusy == true)
                    .accessibilityIdentifier("purchaseDetails.done")
            }
        }
        .pennySolidBars()
        .sheet(isPresented: $choosingFromInbox) {
            PurchaseReceiptInboxSheet { file in attach(file) }
                .environment(shell)
        }
        .sensoryFeedback(.selection, trigger: pages.tripId)
        .sensoryFeedback(.selection, trigger: pages.receipt)
        .task {
            await shell.receiptInbox.refresh()
        }
        .accessibilityIdentifier("screen.purchaseDetails")
    }

    // MARK: Receipt

    private var offersInbox: Bool {
        shell.receiptInbox.isEnabled && shell.receiptInbox.toAttachCount > 0
    }

    @ViewBuilder private var receipt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Receipt").cardSectionHeader().padding(.horizontal, 4)
            VStack(spacing: 0) {
                if let attached = pages.receipt {
                    attachedRow(attached)
                    Divider()
                } else if twoColumn, let upload = pages.upload, upload.isSupported {
                    dropZone(upload)
                    Divider()
                }
                if let upload = pages.upload {
                    switch upload.phase {
                    case .idle: EmptyView()
                    case .reading:
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading the file…").foregroundStyle(PennyColor.secondaryLabel)
                            Spacer()
                        }
                        .padding(16)
                        Divider()
                    case .uploading(let name, let fraction):
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 12) {
                                Text("Uploading \(name)… \(ReceiptText.percent(fraction))")
                                    .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                                Spacer(minLength: 0)
                                // As in every form's Receipt group: an upload can be stopped.
                                Button("Cancel upload", systemImage: "xmark") { upload.cancel() }
                                    .labelStyle(.iconOnly)
                                    .font(.footnote.weight(.bold))
                                    .foregroundStyle(PennyColor.secondaryLabel)
                                    .frame(width: Metrics.minTouchTarget, height: Metrics.minTouchTarget)
                                    .background(PennyColor.fill, in: Circle().inset(by: 6))
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("receiptUpload.cancel")
                            }
                            ProgressView(value: fraction).tint(PennyColor.tint)
                                .accessibilityIdentifier("receiptUpload.progress")
                        }
                        .padding(.leading, 16)
                        .padding(.trailing, 8)
                        .padding(.vertical, 10)
                        Divider()
                    case .failed(let failure):
                        StatusBanner(tone: .error, title: "Couldn't attach the receipt", message: failure.message) {
                            HStack(spacing: 8) {
                                if failure.canRetry {
                                    InlineActionButton("Try again") { upload.retry() }
                                        .accessibilityIdentifier("receiptUpload.retry")
                                }
                                Button("Dismiss") { upload.dismiss() }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(PennyColor.secondaryLabel)
                                    .buttonStyle(.plain)
                                    .frame(minHeight: Metrics.minTouchTarget)
                                    .accessibilityIdentifier("receiptUpload.dismiss")
                            }
                        }
                        .padding(8)
                        .accessibilityIdentifier("receiptUpload.error")
                        Divider()
                    }
                    buttons(upload)
                }
            }
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            if let footer = receiptFooter {
                Text(footer).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
                    .accessibilityIdentifier("purchaseDetails.receiptHint")
            }
        }
    }

    private var receiptFooter: String? {
        guard let upload = pages.upload else { return nil }
        if !upload.isSupported { return ReceiptText.demo }
        if !upload.isAvailable { return ReceiptText.offline }
        if pages.receipt == nil, offersInbox, !twoColumn {
            return "From Inbox lists the receipts emailed to your Penny address."
        }
        return nil
    }

    private func attachedRow(_ receipt: ReceiptReference) -> some View {
        HStack(spacing: 12) {
            // Tap to look at it, as in every form's Receipt group.
            Button {
                previewing = ReceiptPreviewRequest(receipt: receipt)
            } label: {
                HStack(spacing: 12) {
                    ReceiptThumbnail(mime: receipt.mime)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(receipt.name).font(.headline).foregroundStyle(PennyColor.label)
                            .lineLimit(1).truncationMode(.middle)
                        Text(ReceiptText.detail(mime: receipt.mime, bytes: pages.upload?.sizes[receipt.id]))
                            .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the receipt")
            .accessibilityIdentifier("purchaseDetails.openReceipt")
            Button("Remove receipt", systemImage: "xmark") {
                withAnimation(.snappy(duration: 0.25)) { pages.receipt = nil }
            }
            .labelStyle(.iconOnly)
            .font(.footnote.weight(.bold))
            .foregroundStyle(PennyColor.secondaryLabel)
            .frame(width: Metrics.minTouchTarget, height: Metrics.minTouchTarget)
            .background(PennyColor.fill, in: Circle().inset(by: 4))
            .buttonStyle(.plain)
            .accessibilityIdentifier("purchaseDetails.removeReceipt")
        }
        .padding(16)
        .transition(.opacity.combined(with: .move(edge: .top)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("purchaseDetails.receipt")
        .receiptViewer($previewing) { request in
            ReceiptPreviewView(
                receipt: request.receipt, transfers: shell.receipts,
                localData: pages.upload?.localData(for: request.receipt.id),
                context: nil, onRemove: { pages.receipt = nil })
        }
    }

    private func dropZone(_ upload: ReceiptUploadModel) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "icloud.and.arrow.up").font(.title2).accessibilityHidden(true)
            Text("Drop a photo or PDF here")
        }
        .foregroundStyle(PennyColor.secondaryLabel)
        .frame(maxWidth: .infinity, minHeight: 130)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    dropTargeted ? PennyColor.tint : PennyColor.separator, style: StrokeStyle(lineWidth: 1.5, dash: [5])
                )
        }
        .padding(16)
        .dropDestination(for: DroppedReceiptFile.self) { files, _ in
            guard let file = files.first, upload.isAvailable, !upload.isBusy else { return false }
            upload.beginReading()
            Task {
                let result = await Task.detached {
                    defer { ReceiptFileCache.standard.remove(file.url) }
                    return Result { () throws(ReceiptRefusal) in
                        try ReceiptRules.check(fileAt: file.url, sniffs: true)
                    }
                }.value
                guard upload.phase == .reading else { return }
                switch result {
                case .success(let candidate): upload.upload(candidate)
                case .failure(let refusal): upload.refuse(refusal)
                }
            }
            return true
        } isTargeted: {
            dropTargeted = $0
        }
        .accessibilityIdentifier("purchaseDetails.drop")
    }

    private func buttons(_ upload: ReceiptUploadModel) -> some View {
        HStack(spacing: 0) {
            receiptButton("Photo", systemImage: "photo") { picker = .photo }
                .accessibilityIdentifier("purchaseDetails.receiptPhoto")
            Divider()
            receiptButton("File or PDF", systemImage: "doc.text") { picker = .file }
                .accessibilityIdentifier("purchaseDetails.receiptFile")
            if offersInbox, !twoColumn {
                Divider()
                receiptButton("From Inbox", systemImage: "tray") { choosingFromInbox = true }
                    .disabled(!shell.receiptInbox.isAvailable)
                    .accessibilityIdentifier("purchaseDetails.receiptInbox")
            }
        }
        .frame(minHeight: twoColumn ? 64 : 76)
        .fixedSize(horizontal: false, vertical: true)
        .disabled(upload.isBusy || !upload.isAvailable)
        .receiptPickers($picker, upload: upload)
    }

    private func receiptButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if twoColumn {
                    Label(title, systemImage: systemImage)
                } else {
                    VStack(spacing: 6) {
                        Image(systemName: systemImage).font(.title3)
                        Text(title)
                    }
                }
            }
            .font(.body.weight(.medium))
            .foregroundStyle(PennyColor.tintText)
            .frame(maxWidth: .infinity, minHeight: twoColumn ? 64 : 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// iPad: the Inbox's emailed receipts listed in place.
    private var inboxList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("From Inbox").cardSectionHeader().padding(.horizontal, 4)
            DetailCard {
                ForEach(PurchaseReceiptInboxSheet.receipts(shell)) { receipt in
                    PurchaseInboxReceiptRow(receipt: receipt, compact: true) { attach($0) }
                }
            }
            Text("Receipts emailed to your Penny address. An attached one leaves the Inbox when you add the expense.")
                .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
        }
    }

    private func attach(_ file: WireReceiptInboxFile) {
        pages.upload?.cancel()
        withAnimation(.snappy(duration: 0.25)) { pages.receipt = ReceiptInboxRules.reference(file) }
    }

    // MARK: Repeat

    /// A shared expense paid in another currency than its household's can't repeat (shared rules
    /// stay in the household's currency). A personal one repeats in the currency it was paid in,
    /// as in Add entry (contract 2.8.0).
    private var repeatBlocked: String? {
        if let shared = pages.split.shared, pages.split.target != nil {
            return shared.draft.isForeign
                ? "Paid in \(item.currency), it can't repeat: repeating expenses stay in \(shared.draft.currency ?? "the household's currency")."
                : nil
        }
        return nil
    }

    @ViewBuilder private var repeats: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repeat").cardSectionHeader().padding(.horizontal, 4)
            RepeatPicker(selection: $pages.frequency)
                .pickerStyle(.segmented)
                .controlSize(.large)
                .disabled(repeatBlocked != nil)
                .accessibilityIdentifier("purchaseDetails.repeat")
            if let frequency = pages.frequency, repeatBlocked == nil {
                let next = Recurrence.next(after: date, frequency: frequency, anchorDay: date.day)
                DetailCard(dividerInset: 16) {
                    DetailRow(title: "Every") {
                        Text(PurchaseDetailsText.every(frequency, date: date)).foregroundStyle(
                            PennyColor.secondaryLabel)
                    }
                    DetailRow(title: "Next") {
                        Text(CurrencyText.mediumDay(next)).foregroundStyle(PennyColor.secondaryLabel)
                            .contentTransition(.opacity)
                    }
                    .accessibilityIdentifier("purchaseDetails.next")
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                footnote(
                    PurchaseDetailsText.sentence(
                        title: title, amount: amountText, frequency: frequency, date: date, next: next))
            } else {
                footnote(repeatBlocked ?? "Repeating creates a schedule you can pause in Recurring.")
            }
        }
    }

    private var amountText: String { PurchaseText.paid(item, home: home) }

    // MARK: Trip

    @ViewBuilder private var trip: some View {
        if pages.split.target == nil, !trips.isEmpty || !sharedTrips.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Trip").cardSectionHeader().padding(.horizontal, 4)
                DetailCard {
                    PurchaseChoiceRow(symbol: "xmark", title: "No trip", detail: nil, selected: pages.tripId == nil) {
                        pages.tripId = nil
                    }
                    .accessibilityIdentifier("purchaseDetails.noTrip")
                    ForEach(trips, id: \.id) { trip in
                        PurchaseChoiceRow(
                            symbol: "airplane", title: trip.name, detail: PurchaseDetailsText.tripDetail(trip),
                            selected: pages.tripId == trip.id
                        ) { pages.tripId = trip.id }
                        .accessibilityIdentifier("purchaseDetails.trip.\(trip.id)")
                    }
                }
                if let shared = sharedTrips.first {
                    footnote(
                        twoColumn
                            ? "Shared trips, like \(shared.name), are under Split."
                            : "Shared trips, like \(shared.name), are under Split, so the expense is shared with the trip."
                    )
                }
            }
        }
    }

    // MARK: Note

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Note").cardSectionHeader().padding(.horizontal, 4)
            TextField("Anything you'd like to remember", text: $pages.note, axis: .vertical)
                .focused($noteFocused)
                .lineLimit(2...6)
                .padding(16)
                .frame(minHeight: 76, alignment: .topLeading)
                .background(
                    PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                )
                .accessibilityIdentifier("purchaseDetails.note")
        }
    }

    private func footnote(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A file dropped on the iPad's receipt drop zone, copied into the receipt cache.
nonisolated struct DroppedReceiptFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .item) { received in
            DroppedReceiptFile(url: try ReceiptFileCache.standard.copy(received.file))
        }
    }
}

/// The page's words.
enum PurchaseDetailsText {
    /// "Sunday", "the 8th", "Nov 8".
    static func every(_ frequency: RecurrenceFrequency, date: CalendarDate) -> String {
        switch frequency {
        case .weekly: CurrencyText.weekday(date)
        case .monthly: "The \(ordinal(date.day))"
        case .yearly: CurrencyText.day(date)
        }
    }

    /// "Penny adds Metro, $54.18, each Sunday from Nov 15. Pause or change it in Recurring."
    static func sentence(
        title: String, amount: String, frequency: RecurrenceFrequency, date: CalendarDate, next: CalendarDate
    ) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let when: String
        switch frequency {
        case .weekly: when = "each \(CurrencyText.weekday(date))"
        case .monthly: when = "on the \(ordinal(date.day)) of each month"
        case .yearly: when = "each year on \(CurrencyText.day(date))"
        }
        return "Penny adds \(name), \(amount), \(when) from \(CurrencyText.day(next)). Pause or change it in Recurring."
    }

    /// "Dec 4–6 · just you".
    static func tripDetail(_ trip: Trip) -> String {
        let first = CurrencyText.day(trip.startDate)
        let dates: String
        if trip.startDate == trip.endDate {
            dates = first
        } else if trip.startDate.year == trip.endDate.year, trip.startDate.month == trip.endDate.month {
            dates = "\(first)–\(trip.endDate.day)"
        } else {
            dates = "\(first) – \(CurrencyText.day(trip.endDate))"
        }
        return "\(dates) · just you"
    }

    static func ordinal(_ day: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: day)) ?? "\(day)"
    }
}

// MARK: From Inbox

/// `iphone-capture-receipt-inbox`: the emailed receipts, newest first, each with Attach; one
/// that matches a purchase says so. An email with several files asks which one, and a sender
/// that couldn't be verified is marked, as in the forms' From inbox.
struct PurchaseReceiptInboxSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let choose: (WireReceiptInboxFile) -> Void

    static func receipts(_ shell: ShellModel) -> [WireReceiptInboxItem] {
        shell.receiptInbox.list(.toAttach).filter { file($0) != nil }.sorted { $0.receivedAt > $1.receivedAt }
    }

    /// The file Attach takes when there is nothing to choose between: the first attachment,
    /// else the email itself.
    static func file(_ receipt: WireReceiptInboxItem) -> WireReceiptInboxFile? {
        let files = ReceiptInboxRules.attachableFiles(receipt)
        return files.first { $0.kind == "attachment" } ?? files.first
    }

    /// The files Attach offers: every attachment when the email has more than one.
    static func choices(_ receipt: WireReceiptInboxItem) -> [WireReceiptInboxFile] {
        let attachments = ReceiptInboxRules.attachableFiles(receipt).filter { $0.kind == "attachment" }
        return attachments.count > 1 ? attachments : file(receipt).map { [$0] } ?? []
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    let receipts = Self.receipts(shell)
                    if receipts.isEmpty {
                        Text("Nothing to attach.").foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
                    } else {
                        DetailCard {
                            ForEach(receipts) { receipt in
                                PurchaseInboxReceiptRow(receipt: receipt, compact: false) { file in
                                    choose(file)
                                    dismiss()
                                }
                            }
                        }
                    }
                    Text(
                        "Newest first. An attached receipt leaves Emailed receipts and goes with the expense when you add it."
                    )
                    .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).padding(.horizontal, 4)
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, 8)
            }
            .background(PennyColor.background)
            .navigationTitle("From Inbox")
            .navigationSubtitle("Emailed receipts")
            .toolbarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("purchaseReceiptInbox.close")
                }
            }
            .pennySolidBars()
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("screen.purchaseReceiptInbox")
    }
}

/// One emailed receipt with Attach: the sender, when, the subject and its files, and "Matches a
/// purchase" when one in To review looks like it.
struct PurchaseInboxReceiptRow: View {
    @Environment(ShellModel.self) private var shell
    let receipt: WireReceiptInboxItem
    let compact: Bool
    let attach: (WireReceiptInboxFile) -> Void

    private var matchesPurchase: Bool {
        shell.purchaseInbox.toReview.contains { item in
            !PurchaseInboxRules.matches(item, ledger: nil, receipts: [receipt], accountId: nil, claimed: []).isEmpty
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon.neutral(symbol: "scroll", size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: ReceiptInboxText.sender(receipt)).font(.headline).lineLimit(1)
                    if !receipt.senderVerified { UnverifiedBadge() }
                    Spacer(minLength: 8)
                    Text(PurchaseText.capturedWhen(receipt.receivedAt, now: shell.now()))
                        .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                }
                Text(
                    verbatim:
                        "\(compact ? "" : ReceiptInboxText.subject(receipt) + " · ")\(InboxText.files(receipt.files.count))"
                )
                .font(.subheadline).foregroundStyle(PennyColor.secondaryLabel).lineLimit(2)
                if matchesPurchase {
                    PurchaseChip(title: "Matches a purchase", symbol: "link", tone: .match).padding(.top, 4)
                }
            }
            let choices = PurchaseReceiptInboxSheet.choices(receipt)
            Group {
                if choices.count > 1 {
                    // Several files: say which one, instead of silently taking the first.
                    Menu {
                        ForEach(choices) { file in
                            Button("\(ReceiptInboxRules.fileLabel(file)) · \(InboxText.fileDetail(file))") {
                                attach(file)
                            }
                        }
                    } label: {
                        attachLabel
                    }
                } else {
                    Button {
                        if let file = choices.first { attach(file) }
                    } label: {
                        attachLabel
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Attach \(ReceiptInboxText.sender(receipt)) receipt")
            .accessibilityIdentifier("purchaseReceiptInbox.attach.\(receipt.id)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var attachLabel: some View {
        Text("Attach")
            .font(.body.weight(.semibold))
            .foregroundStyle(PennyColor.tintText)
            .padding(.horizontal, 18)
            .frame(minHeight: Metrics.minTouchTarget)
            .background(PennyColor.fill, in: Capsule())
    }
}
