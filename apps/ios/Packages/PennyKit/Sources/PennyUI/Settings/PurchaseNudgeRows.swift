import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Settings › Preferences › Purchases to review and Show merchants and amounts
/// (`iphone-capture-nudge-setting`, MAZ-291). Off by default. Turning the reminder on asks for
/// notification permission (only then); merchants and amounts stay off the Lock Screen unless
/// the second switch is on. On iPad (`ipad-shortcuts-settings`) the reminder's row shows On or
/// Off and a tap switches it.
struct PurchaseNudgeRows: View {
    @Environment(ShellModel.self) private var shell
    let nudge: PurchaseNudge

    var body: some View {
        if shell.route.settingsIsColumn {
            Button {
                set(!nudge.notifies)
            } label: {
                HStack {
                    title
                    Spacer(minLength: 8)
                    Text(nudge.notifies ? "On" : "Off").foregroundStyle(PennyColor.secondaryLabel)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(nudge.notifies ? "On" : "Off")
            .cardSettingsRow()
            .accessibilityIdentifier("settings.purchaseNudge")
        } else {
            HStack {
                title
                Spacer(minLength: 8)
                Toggle("Purchases to review", isOn: Binding(get: { nudge.notifies }, set: set))
                    .labelsHidden()
                    .tint(PennyColor.tint)
            }
            .accessibilityElement(children: .combine)
            .cardSettingsRow()
            .accessibilityIdentifier("settings.purchaseNudge")
        }
        if nudge.notifies {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Show merchants and amounts")
                    Text("On the Lock Screen too").font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                }
                .padding(.leading, 42)
                Spacer(minLength: 8)
                Toggle(
                    "Show merchants and amounts",
                    isOn: Binding(
                        get: { nudge.showsDetails },
                        set: { on in
                            Task {
                                await nudge.setShowsDetails(
                                    on, waiting: shell.purchaseInbox.toReview, home: home, now: shell.now())
                            }
                        })
                )
                .labelsHidden()
                .tint(PennyColor.tint)
            }
            .accessibilityElement(children: .combine)
            .cardSettingsRow()
            .accessibilityIdentifier("settings.purchaseNudgeDetails")
        }
    }

    private var title: some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text("Purchases to review")
                Text(ShortcutsText.nudgeDetail).font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "moon")
        }
        .labelStyle(.settingsRow)
    }

    private var home: String { shell.workspace.load.ledger?.currency.rawValue ?? Currency.cad.rawValue }

    private func set(_ on: Bool) {
        Task { await nudge.setNotifies(on, waiting: shell.purchaseInbox.toReview, home: home, now: shell.now()) }
    }
}

/// The Shortcuts and reminder words, decided without a view.
enum ShortcutsText {
    static let nudgeDetail = "At 8 PM, only when some are waiting"

    /// "2 cards" on the Settings row; nothing before any.
    static func cards(_ count: Int) -> String? {
        switch count {
        case 0: nil
        case 1: "1 card"
        default: "\(count) cards"
        }
    }

    static func nudgeFooter(device: String) -> String {
        "An evening reminder on this \(device) when Apple Pay purchases wait in your Inbox, never when you pay. "
            + "It shows only how many unless you turn on merchants and amounts."
    }

    static let nudgeDenied =
        "Notifications are off for Penny, so Purchases to review stays off. Turn them on in iOS Settings to get it."
}
