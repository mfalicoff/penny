import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

struct InboxSelection: Hashable, Identifiable {
    let id: String
}

/// One email's receipts (`receipt-inbox-item` card): the files in order (the email first),
/// each opening the receipt viewer, then Attach to…, New expense, Done (partly attached) and
/// Discard.
struct ReceiptInboxItemView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    let id: String
    /// Called after attaching: the inbox shows the confirmation and this page closes.
    let attached: (ReceiptAttachment) -> Void
    @State private var previewing: ReceiptPreviewRequest?
    @State private var attaching = false
    @State private var confirm: Confirm?
    @State private var problem: String?

    enum Confirm: String, Identifiable {
        case discard, done
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let item = shell.receiptInbox.item(id: id) {
                content(item)
            } else {
                PennyStateView(.unavailable, title: "This receipt isn't available", message: InboxText.unavailable)
            }
        }
        .background(PennyColor.background)
        .navigationTitle("Email")
        .toolbarTitleDisplayModeInline()
        .accessibilityIdentifier("screen.receiptInboxItem")
    }

    private func content(_ item: WireReceiptInboxItem) -> some View {
        let available = shell.receiptInbox.isAvailable
        let attachable = !ReceiptInboxRules.attachableFiles(item).isEmpty
        return List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: ReceiptInboxText.sender(item))
                        .font(.title3.weight(.semibold))
                        .accessibilityIdentifier("receiptInboxItem.sender")
                    Text(verbatim: ReceiptInboxText.subject(item))
                        .font(.body)
                        .foregroundStyle(PennyColor.secondaryLabel)
                        .accessibilityIdentifier("receiptInboxItem.subject")
                    Text(verbatim: InboxText.received(item)).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    if !item.senderVerified {
                        UnverifiedBadge().accessibilityIdentifier("receiptInboxItem.unverified")
                    }
                    if let progress = ReceiptInboxRules.progress(item) {
                        Text(verbatim: progress).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    }
                    if let expiry = ReceiptInboxRules.expiryNotice(item, now: Date()) {
                        Text(verbatim: expiry).font(.footnote.weight(.semibold)).foregroundStyle(PennyColor.pending)
                            .accessibilityIdentifier("receiptInboxItem.expiry")
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            if !available {
                Section {
                    StatusBanner(tone: .offline, title: "You're offline", message: InboxText.offline)
                }
            }
            if let problem {
                Section {
                    StatusBanner(tone: .error, title: "Something went wrong", message: problem)
                        .accessibilityIdentifier("receiptInboxItem.error")
                }
            }
            CardSection("Receipts") {
                ForEach(ReceiptInboxRules.orderedFiles(item)) { file in
                    Button {
                        previewing = ReceiptPreviewRequest(receipt: ReceiptInboxRules.reference(file))
                    } label: {
                        InboxFileRow(file: file)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the receipt")
                    .accessibilityIdentifier("inboxFile.\(file.receiptId)")
                }
            }
            Section {
                PennyButton("Attach to…", systemImage: "paperclip") { attaching = true }
                    .disabled(!available || !attachable)
                    .accessibilityIdentifier("receiptInboxItem.attach")
                PennyButton("New expense", systemImage: "plus", role: .secondary) { newExpense(item) }
                    .disabled(!available || !attachable)
                    .accessibilityIdentifier("receiptInboxItem.newExpense")
                if item.status == "partly_attached" {
                    PennyButton("Done", systemImage: "checkmark", role: .secondary) { confirm = .done }
                        .disabled(!available)
                        .accessibilityIdentifier("receiptInboxItem.done")
                }
                PennyButton("Discard", systemImage: "trash", role: .destructive) { confirm = .discard }
                    .disabled(!available)
                    .accessibilityIdentifier("receiptInboxItem.discard")
            } footer: {
                if item.status == "partly_attached" {
                    Text("Done keeps the attached receipts and deletes the rest.")
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        }
        .insetGroupedList()
        .receiptViewer($previewing) { request in
            ReceiptPreviewView(receipt: request.receipt, transfers: shell.receipts, context: nil)
        }
        .sheet(isPresented: $attaching) {
            ReceiptAttachSheet(item: item) { done in
                attaching = false
                attached(done)
            }
            .environment(shell)
        }
        .confirmationDialog(
            confirm == .done ? "Mark this email as done?" : "Discard this email?",
            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
            titleVisibility: .visible, presenting: confirm
        ) { kind in
            Button(kind == .done ? "Done" : "Discard", role: .destructive) { Task { await run(kind, item) } }
                .accessibilityIdentifier("receiptInboxItem.confirm")
            Button("Cancel", role: .cancel) {}
        } message: { kind in
            Text(verbatim: kind == .done ? ReceiptInboxRules.doneMessage(item) : ReceiptInboxRules.discardMessage(item))
        }
    }

    private func run(_ kind: Confirm, _ item: WireReceiptInboxItem) async {
        let failure =
            kind == .done ? await shell.receiptInbox.finish(item) : await shell.receiptInbox.discard(item)
        if let failure {
            problem = failure
        } else {
            dismiss()
        }
    }

    /// Add entry as an expense: dated the day the email arrived (in this time zone), titled
    /// with the sender, the amount left empty, the preselected file attached.
    private func newExpense(_ item: WireReceiptInboxItem) {
        guard
            let file = ReceiptInboxRules.attachableFiles(item).first(where: { $0.kind == "attachment" })
                ?? ReceiptInboxRules.attachableFiles(item).first
        else { return }
        let title = ReceiptInboxText.sender(item)
        shell.openInboxExpense(
            InboxEntryPrefill(
                title: title == "Unknown sender" ? "" : String(title.prefix(100)),
                date: ReceiptInboxRules.receivedDay(item.receivedAt),
                receipt: ReceiptInboxRules.reference(file)))
    }
}
