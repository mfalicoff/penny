import Foundation
import Observation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// What the attach sheet's steps share: the chosen file, the shared expenses read for the
/// suggestions, and the entry being confirmed. Each step is its own view that reads this, so a
/// pushed step follows its changes: a `navigationDestination` built from the sheet's own `@State`
/// kept the values from the moment of the push, so Confirm opened blank and the pushed entry step
/// stayed on "Looking for expenses…" (MAZ-301).
@MainActor @Observable
final class ReceiptAttachFlow {
    var file: WireReceiptInboxFile?
    var path: [ReceiptAttachSheet.Step] = []
    var shared: [AttachTarget] = []
    var loadingShared = false
    /// The entry being confirmed, as last read (a 409 replaces it with the server's values).
    var confirming: AttachTarget?

    /// Opens Confirm for `target`.
    func confirm(_ target: AttachTarget) {
        confirming = target
        path.append(.confirm(target.id))
    }
}

/// The attach sheet (`receipt-attach-sheet` card): which file (skipped for a one-file email),
/// which entry (Suggested, and Search across every expense), then Confirm with the file's
/// first page, the entry card and the notes, and Attach. Nothing is linked before Attach.
struct ReceiptAttachSheet: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let item: WireReceiptInboxItem
    let attached: (ReceiptAttachment) -> Void

    enum Step: Hashable {
        case entry
        case confirm(String)
    }

    @State private var flow = ReceiptAttachFlow()

    var body: some View {
        @Bindable var flow = flow
        NavigationStack(path: $flow.path) {
            Group {
                if ReceiptInboxRules.attachableFiles(item).count > 1 {
                    AttachFileStep(item: item, flow: flow)
                } else {
                    AttachEntryStep(item: item, flow: flow)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("receiptAttach.cancel")
                }
            }
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .entry: AttachEntryStep(item: item, flow: flow)
                case .confirm: AttachConfirmDestination(item: item, flow: flow, finish: finish)
                }
            }
            .pennySolidBars()
        }
        .onAppear {
            if flow.file == nil { flow.file = ReceiptInboxRules.preselectedFile(item).flatMap { $0.linked ? nil : $0 } }
            if flow.file == nil { flow.file = ReceiptInboxRules.attachableFiles(item).first }
        }
        .task { await loadShared() }
        .accessibilityIdentifier("screen.receiptAttach")
    }

    /// The row identifier's model id (`entry-<id>` or `shared-<id>`).
    static func key(_ target: AttachTarget) -> String {
        switch target {
        case .personal(let entry): "entry-\(entry.id)"
        case .shared(let expense, _): "shared-\(expense.id)"
        }
    }

    private func loadShared() async {
        guard let attacher = shell.receiptAttacher, shell.households.isAvailable else { return }
        flow.loadingShared = true
        defer { flow.loadingShared = false }
        if shell.households.load == .idle { await shell.households.refresh() }
        flow.shared = await attacher.sharedTargets(
            shell.households.households, received: ReceiptInboxRules.receivedDay(item.receivedAt))
    }

    private func finish(_ attachment: ReceiptAttachment) {
        attached(attachment)
        dismiss()
        Task {
            await shell.receiptInbox.linksChanged()
            if case .shared(let expense, _) = attachment.target {
                await shell.households.model(for: expense.householdId)?.didSave()
            }
        }
    }
}

/// Which file: the email's attachable files, the first one preselected, then Next.
private struct AttachFileStep: View {
    let item: WireReceiptInboxItem
    let flow: ReceiptAttachFlow

    var body: some View {
        List {
            Section {
                ForEach(ReceiptInboxRules.attachableFiles(item)) { candidate in
                    Button {
                        flow.file = candidate
                    } label: {
                        HStack {
                            InboxFileRow(file: candidate)
                            if flow.file?.receiptId == candidate.receiptId {
                                Image(systemName: "checkmark").foregroundStyle(PennyColor.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(flow.file?.receiptId == candidate.receiptId ? .isSelected : [])
                    .accessibilityIdentifier("attachFile.\(candidate.receiptId)")
                }
            } footer: {
                Text("The first attachment is usually the merchant's receipt.")
            }
            Section {
                PennyButton("Next") { flow.path.append(.entry) }
                    .disabled(flow.file == nil)
                    .accessibilityIdentifier("receiptAttach.next")
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        .insetGroupedList()
        .navigationTitle("Which receipt?")
        .toolbarTitleDisplayModeInline()
    }
}

/// Which entry: Suggested (no receipt, within a week of the email), or Search across every expense.
private struct AttachEntryStep: View {
    @Environment(ShellModel.self) private var shell
    let item: WireReceiptInboxItem
    let flow: ReceiptAttachFlow
    @State private var query = ""

    private var targets: [AttachTarget] {
        let personal = shell.workspace.load.ledger.map(ReceiptInboxRules.personalTargets) ?? []
        return personal + flow.shared
    }

    var body: some View {
        let received = ReceiptInboxRules.receivedDay(item.receivedAt)
        let all = targets
        let suggested = ReceiptInboxRules.suggestions(all, received: received)
        let results = ReceiptInboxRules.search(all, query: query)
        List {
            if query.isEmpty {
                Section {
                    if suggested.isEmpty {
                        Text(
                            flow.loadingShared
                                ? "Looking for expenses around \(EntryText.day(received, today: shell.today))…"
                                : "No expense without a receipt within a week of this email. Search for one instead."
                        )
                        .foregroundStyle(PennyColor.secondaryLabel)
                    }
                    ForEach(suggested) { target in targetRow(target) }
                } header: {
                    Text("Suggested").cardSectionHeader()
                        // On the header: on the section it replaced every row's own identifier.
                        .accessibilityIdentifier("receiptAttach.suggested")
                } footer: {
                    Text("Expenses without a receipt, up to 7 days either side of the day this email arrived.")
                }
            } else {
                CardSection("Results") {
                    if results.isEmpty {
                        Text("No expense matches \u{201C}\(query)\u{201D}.").foregroundStyle(PennyColor.secondaryLabel)
                    }
                    ForEach(results.prefix(50)) { target in targetRow(target) }
                }
            }
        }
        .insetGroupedList()
        .searchable(text: $query, prompt: "Search expenses")
        .navigationTitle("Attach to…")
        .toolbarTitleDisplayModeInline()
    }

    private func targetRow(_ target: AttachTarget) -> some View {
        Button {
            flow.confirm(target)
        } label: {
            AttachTargetCard(target: target, framed: false)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("attachTarget.\(ReceiptAttachSheet.key(target))")
    }
}

/// Confirm, once the file and the entry are known (both are, by the time it is pushed).
private struct AttachConfirmDestination: View {
    let item: WireReceiptInboxItem
    let flow: ReceiptAttachFlow
    let finish: (ReceiptAttachment) -> Void

    var body: some View {
        if let target = flow.confirming, let file = flow.file {
            AttachConfirmStep(item: item, file: file, target: target) { result in
                switch result {
                case .attached(let attachment): finish(attachment)
                case .changed(let fresh): flow.confirming = fresh
                }
            }
        } else {
            PennyStateView(.loading, title: "Opening…")
        }
    }
}

/// An entry as the attach sheet shows it: category icon, title, total and date, the household
/// for a shared expense.
struct AttachTargetCard: View {
    @Environment(ShellModel.self) private var shell
    let target: AttachTarget
    var framed = true

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(symbol: symbol, color: color, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(target.title).font(.headline).foregroundStyle(PennyColor.label).lineLimit(2)
                Text(InboxText.targetDetail(target, currency: shell.currency, today: shell.today))
                    .font(.subheadline)
                    .foregroundStyle(PennyColor.secondaryLabel)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: Metrics.minTouchTarget)
        .padding(framed ? 12 : 0)
        .background {
            if framed {
                RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous).fill(PennyColor.surface)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch target {
        case .personal(let entry):
            EntryText.tileSymbol(entry.kind, category: shell.workspace.load.ledger?.category(id: entry.categoryId))
        case .shared(let expense, _): expense.category.symbol
        }
    }

    private var color: Color {
        switch target {
        case .personal(let entry):
            EntryText.tileColor(
                entry.kind, category: shell.workspace.load.ledger?.category(id: entry.categoryId), id: entry.categoryId)
        case .shared(let expense, _): expense.category.tint
        }
    }
}

/// Confirm: the file's first page (the full viewer one tap away), the entry, the notes, then
/// Attach. A shared expense that changed meanwhile comes back here with its new values.
struct AttachConfirmStep: View {
    @Environment(ShellModel.self) private var shell
    let item: WireReceiptInboxItem
    let file: WireReceiptInboxFile
    let target: AttachTarget
    let finished: (Outcome) -> Void

    enum Outcome {
        case attached(ReceiptAttachment)
        case changed(AttachTarget)
    }

    @State private var previewing: ReceiptPreviewRequest?
    @State private var saving = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    previewing = ReceiptPreviewRequest(receipt: ReceiptInboxRules.reference(file))
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        ReceiptFirstPage(file: file)
                        InboxFileRow(file: file)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the receipt")
                .accessibilityIdentifier("receiptAttach.preview")
                AttachTargetCard(target: target)
                notes
                if let problem {
                    StatusBanner(tone: .error, title: "Couldn't attach the receipt", message: problem)
                        .accessibilityIdentifier("receiptAttach.error")
                }
                PennyButton(saving ? "Attaching…" : "Attach", systemImage: "paperclip") {
                    Task { await attach() }
                }
                .disabled(saving || !shell.receiptInbox.isAvailable)
                .accessibilityLabel(InboxText.attachLabel(file, target, currency: shell.currency))
                .accessibilityIdentifier("receiptAttach.confirm")
            }
            .padding(Metrics.gutter)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(PennyColor.background)
        .navigationTitle("Attach receipt")
        .toolbarTitleDisplayModeInline()
        .receiptViewer($previewing) { request in
            ReceiptPreviewView(receipt: request.receipt, transfers: shell.receipts, context: nil)
        }
    }

    @ViewBuilder
    private var notes: some View {
        if let household = target.householdName {
            note(
                "Members of \(household) will be able to see this receipt.", symbol: "person.2"
            )
            .accessibilityIdentifier("receiptAttach.sharedNote")
        }
        if let current = target.receiptName {
            note(
                "This replaces \(current). The current receipt stays in Penny and can be attached again.",
                symbol: "arrow.triangle.2.circlepath"
            )
            .accessibilityIdentifier("receiptAttach.replaceNote")
        }
        if !item.senderVerified {
            note(
                "Penny couldn't verify who sent this email. Check the receipt before attaching it.",
                symbol: "exclamationmark.shield"
            )
            .accessibilityIdentifier("receiptAttach.unverifiedNote")
        }
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label {
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(PennyColor.secondaryLabel)
        }
        .font(.subheadline)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func attach() async {
        guard let attacher = shell.receiptAttacher else { return }
        saving = true
        defer { saving = false }
        switch await attacher.attach(file, to: target) {
        case .success(let attachment):
            finished(.attached(attachment))
        case .failure(.changed(let fresh)):
            problem = ReceiptAttachFailure.changed(fresh).message
            finished(.changed(fresh))
        case .failure(let failure):
            problem = failure.message
        }
    }
}

/// Entry form › Receipt › From inbox: the inbox as a picker. Choosing a file attaches it to the
/// form the way a finished upload does, with no upload.
struct ReceiptInboxPicker: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let choose: (WireReceiptInboxFile) -> Void
    @State private var previewing: ReceiptPreviewRequest?

    var body: some View {
        NavigationStack {
            List {
                let items = shell.receiptInbox.list(.toAttach)
                if items.isEmpty {
                    Text("Nothing to attach.").foregroundStyle(PennyColor.secondaryLabel)
                }
                ForEach(items) { item in
                    Section {
                        ForEach(ReceiptInboxRules.attachableFiles(item)) { file in
                            HStack {
                                Button {
                                    choose(file)
                                    dismiss()
                                } label: {
                                    InboxFileRow(file: file)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(
                                    "\(ReceiptInboxRules.fileLabel(file)), \(InboxText.fileDetail(file)), from \(ReceiptInboxText.sender(item))"
                                )
                                .accessibilityHint("Attaches it to this entry")
                                .accessibilityIdentifier("inboxFile.\(file.receiptId)")
                                Button("View", systemImage: "eye") {
                                    previewing = ReceiptPreviewRequest(receipt: ReceiptInboxRules.reference(file))
                                }
                                .labelStyle(.iconOnly)
                                .frame(width: Metrics.minTouchTarget, height: Metrics.minTouchTarget)
                                .buttonStyle(.borderless)
                            }
                        }
                    } header: {
                        HStack {
                            Text(verbatim: ReceiptInboxText.sender(item))
                            if !item.senderVerified { UnverifiedBadge() }
                        }
                    } footer: {
                        Text(verbatim: "\(ReceiptInboxText.subject(item)) · \(InboxText.received(item))")
                    }
                }
            }
            .insetGroupedList()
            .navigationTitle("From inbox")
            .toolbarTitleDisplayModeInline()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .neutralToolbarGlyph()
                }
            }
            .receiptViewer($previewing) { request in
                ReceiptPreviewView(receipt: request.receipt, transfers: shell.receipts, context: nil)
            }
            .pennySolidBars()
        }
        .task { await shell.receiptInbox.refresh(.toAttach) }
        .accessibilityIdentifier("screen.receiptInboxPicker")
    }
}
