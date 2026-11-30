import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The words of where a purchase came from (MAZ-297, `iphone-notification-inbox`,
/// `iphone-notification-merged`), decided without a view so tests read them.
enum PurchaseSourceText {
    /// Whether the list shows where each purchase came from: once any came from a notification.
    /// A list of Apple Pay taps only stays as before, with no badges.
    static func showsSources(_ items: [WirePurchaseInboxItem]) -> Bool {
        items.contains { PurchaseSources.sources(of: $0).contains { $0.source.isNotification } }
    }

    static func symbol(_ source: PurchaseSourceKind) -> String {
        source.isNotification ? "bell" : "creditcard"
    }

    /// The sheet's caption: "Merged from 2 notifications · Today, 9:12 AM".
    static func mergedCaption(_ item: WirePurchaseInboxItem, now: Date = Date()) -> String {
        let count = PurchaseSources.sources(of: item).count
        return "\(PurchaseSources.mergedText(count)) · \(PurchaseText.capturedWhen(item.capturedAt, now: now))"
    }

    /// What each source gave the draft: "Card and merchant kept", "Same amount and merchant".
    static func role(_ source: WirePurchaseSource, of item: WirePurchaseInboxItem) -> String {
        let merchant = source.merchant == item.merchant
        let card = source.card != nil && source.card == item.card
        switch (merchant, card) {
        case (true, true): return "Card and merchant kept"
        case (false, true): return "Card kept"
        case (true, false) where PurchaseSources.sources(of: item).first == source: return "Merchant kept"
        default: return "Same amount and merchant"
        }
    }

    /// "Same amount, same merchant and a minute apart, from two different apps, so Penny kept one."
    static func mergedNote(_ item: WirePurchaseInboxItem, wide: Bool) -> String {
        let sources = PurchaseSources.sources(of: item)
        let minutes = Int(
            ((sources.map(\.capturedAt).max() ?? 0) - (sources.map(\.capturedAt).min() ?? 0)) / 60_000)
        let apart =
            switch minutes {
            case 0: "at the same time"
            case 1: "a minute apart"
            default: "\(minutes) minutes apart"
            }
        let count = sources.count == 2 ? "two" : "\(sources.count)"
        var note = "Same amount, same merchant and \(apart), from \(count) different apps, so Penny kept one"
        if wide, let kept = sources.first(where: { role($0, of: item) == "Card and merchant kept" }) {
            note += ", with the card and merchant from \(kept.name)"
        }
        return note + ". The notification text stays on this \(SyncBanner.deviceName)."
    }
}

/// A source's badge on a purchase: a bell for a notification ("Wallet"), a card for a tap ("Apple Pay").
struct SourceBadge: View {
    let name: String
    let source: PurchaseSourceKind

    init(_ source: WirePurchaseSource) {
        name = source.name
        self.source = source.source
    }

    init(name: String, source: PurchaseSourceKind) {
        self.name = name
        self.source = source
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: PurchaseSourceText.symbol(source)).font(.caption2.weight(.semibold))
                .foregroundStyle(PennyColor.secondaryLabel).accessibilityHidden(true)
            Text(verbatim: name).foregroundStyle(PennyColor.label)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(PennyColor.fill, in: Capsule())
    }
}

/// "Merged from 2 notifications" (or "Merged" beside the badges on iPad), with the merge symbol.
struct MergedLabel: View {
    let count: Int
    var short = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch").accessibilityHidden(true)
            Text(short ? "Merged" : PurchaseSources.mergedText(count))
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(PennyColor.secondaryLabel)
    }
}

/// The purchase sheet's Sources (`iphone-notification-merged`, `ipad-notification-inbox`): each
/// report's badge, what it gave the draft, its time and the text this device received, with
/// Split into two. Side by side beside the iPad list.
struct PurchaseSourcesSection: View {
    @Environment(ShellModel.self) private var shell
    let item: WirePurchaseInboxItem
    let inPane: Bool
    let split: () async -> Void
    @State private var working = false

    var body: some View {
        let sources = PurchaseSources.sources(of: item)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sources").cardSectionHeader()
                Spacer(minLength: 8)
                Button {
                    Task {
                        working = true
                        await split()
                        working = false
                    }
                } label: {
                    Label("Split into two", systemImage: "arrow.triangle.branch")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(PennyColor.tintText)
                }
                .buttonStyle(.plain)
                .disabled(working || !shell.purchaseInbox.isAvailable)
                .sensoryFeedback(.impact(weight: .light), trigger: working) { old, new in old && !new }
                .accessibilityIdentifier("purchase.splitSources")
            }
            .padding(.horizontal, 4)
            if inPane {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(sources, id: \.idempotencyKey) { card($0, sources: sources) }
                }
            } else {
                ForEach(sources, id: \.idempotencyKey) { card($0, sources: sources) }
            }
            Text(verbatim: PurchaseSourceText.mergedNote(item, wide: inPane))
                .font(.footnote)
                .foregroundStyle(PennyColor.secondaryLabel)
                .padding(.horizontal, 4)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func card(_ source: WirePurchaseSource, sources: [WirePurchaseSource]) -> some View {
        let text = shell.purchaseInbox.notifications.text(forKey: source.idempotencyKey, now: shell.now())
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SourceBadge(source)
                if !inPane {
                    Text(verbatim: PurchaseSourceText.role(source, of: item)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Text(PurchaseText.date(source.capturedAt), format: .dateTime.hour().minute())
            }
            .font(.footnote)
            .foregroundStyle(PennyColor.secondaryLabel)
            if let text {
                ReceivedText(text: text, monospaced: !inPane)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("purchase.source.\(source.idempotencyKey)")
    }
}

/// A notification's text as received: "Title Sample Card / Subtitle Sample Cafe / Body $12.34".
struct ReceivedText: View {
    let text: ReceivedNotification
    var monospaced = false

    var body: some View {
        let lines = [("Title", text.title), ("Subtitle", text.subtitle), ("Body", text.body)]
            .compactMap { label, value in value.map { (label, $0) } }
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lines, id: \.0) { label, value in
                Text("\(Text(label).foregroundStyle(PennyColor.secondaryLabel)) \(Text(verbatim: value))")
                    .foregroundStyle(PennyColor.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(monospaced ? .footnote.monospaced() : .subheadline)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}
