import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

extension ShellModel {
    /// One count for the Inbox (MAZ-291): purchases to review plus emailed receipts to attach. The
    /// same number on Home, in the iPad sidebar and on Penny's app icon.
    var inboxCount: Int { purchaseInbox.toReviewCount + receiptInbox.toAttachCount }

    /// Whether the Inbox has anything to show for this account: purchases on this server, or
    /// emailed receipts.
    var inboxShown: Bool { account != nil && (purchaseInbox.isSupported || receiptInbox.isEnabled) }
}

/// Home's Inbox row (`iphone-home-inbox-badge`): the tray, "Inbox", what waits ("4 purchases and 2
/// receipts to review") and the count in a copper badge. With nothing waiting it stays, says
/// "Nothing to review" with no count, and opens the empty Inbox (owner decision, MAZ-291): on
/// iPhone it is the Inbox's way in.
struct InboxHomeRow: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        Group {
            if shell.inboxShown {
                Button {
                    shell.route.push(.receiptInbox(itemID: nil))
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: "tray")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(PennyColor.tintText)
                            .frame(width: 32)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Inbox").font(.title3.weight(.medium)).foregroundStyle(PennyColor.label)
                            Text(summary).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        if shell.inboxCount > 0 { CountBadge(count: shell.inboxCount) }
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(PennyColor.tertiaryLabel).accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .background(
                        PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Inbox, \(summary)")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("home.receiptInbox")
            }
        }
        .task {
            await shell.receiptInbox.refresh()
            await shell.purchaseInbox.refresh()
        }
    }

    private var summary: String {
        PurchaseInboxRules.inboxSummary(
            purchases: shell.purchaseInbox.toReviewCount, receipts: shell.receiptInbox.toAttachCount)
    }
}

/// The Inbox's count: white on copper, as on Home and the iPad sidebar.
struct CountBadge: View {
    let count: Int
    var selected = false

    var body: some View {
        Text("\(count)")
            .font(.subheadline.weight(.bold).monospacedDigit())
            .foregroundStyle(selected ? PennyColor.tint : Color.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 28, minHeight: 28)
            .background(selected ? Color.white.opacity(0.9) : PennyColor.tint, in: Capsule())
            .accessibilityHidden(true)
    }
}

/// Keeps Penny's app icon count and the evening reminder in step with the Inbox (MAZ-291), and
/// clears both when this account's shell goes (sign-out, the demo).
struct InboxBadgeKeeper: ViewModifier {
    let shell: ShellModel
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: Key(count: shell.inboxCount, purchases: shell.purchaseInbox.toReview.map(\.id))) {
                await update()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { Task { await update() } }
            }
            .onDisappear {
                let nudge = shell.purchaseNudge
                Task {
                    await nudge.setBadge(0)
                    await nudge.reschedule(waiting: [], home: "", now: Date())
                }
            }
    }

    private struct Key: Equatable {
        let count: Int
        let purchases: [String]
    }

    private func update() async {
        guard shell.account != nil else { return }
        let home = shell.workspace.load.ledger?.currency.rawValue ?? Currency.cad.rawValue
        await shell.purchaseNudge.setBadge(shell.inboxCount)
        await shell.purchaseNudge.reschedule(
            waiting: shell.purchaseInbox.toReview, home: home, now: shell.now(), badge: shell.inboxCount)
    }
}
