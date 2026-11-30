import Foundation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The words of Settings › Shortcuts' notification capture (MAZ-297, `iphone-notification-*`),
/// decided without a view so tests read them.
enum NotificationSettingsText {
    static var isPad: Bool { SyncBanner.deviceName == "iPad" }

    static func route(_ source: NotificationSource) -> SettingsRoute {
        switch source {
        case .wallet: .notificationWallet
        case .wealthsimple: .notificationWealthsimple
        case .other: .notificationOther
        }
    }

    static func symbol(_ source: NotificationSource) -> String {
        source == .wallet ? "wallet.bifold" : "bell"
    }

    /// The source's row title in Settings.
    static func title(_ source: NotificationSource) -> String {
        switch source {
        case .wallet: "Wallet"
        case .wealthsimple: "Wealthsimple"
        case .other: "Other apps"
        }
    }

    /// The row's line: "Every card in Wallet, online too", "Amex · general rules".
    static func detail(_ source: NotificationSource, apps: [String]) -> String {
        switch source {
        case .wallet: isPad ? "Every card in Wallet, online purchases too" : "Every card in Wallet, online too"
        case .wealthsimple: isPad ? "Your Wealthsimple credit card" : "Your credit card"
        case .other:
            apps.isEmpty ? "Any card or bank app · general rules" : "\(apps.joined(separator: ", ")) · general rules"
        }
    }

    /// The setup page's app: "Wallet", "Wealthsimple", or the other app set up last ("Amex").
    static func appName(_ source: NotificationSource, apps: [String]) -> String? {
        switch source {
        case .wallet: "Wallet"
        case .wealthsimple: "Wealthsimple"
        case .other: apps.first
        }
    }

    /// "Working · last purchase today, 9:12 AM", or "Not set up" before the first capture.
    static func status(_ last: Date?, now: Date) -> String {
        guard let last else { return "Not set up" }
        let millis = Int64((last.timeIntervalSince1970 * 1000).rounded())
        return "Working · last purchase \(PurchaseText.capturedWhen(millis, now: now).lowercasedFirst)"
    }

    /// The row's time: "9:12 AM", "Yesterday".
    static func lastTime(_ last: Date, now: Date) -> String {
        PurchaseText.listWhen(Int64((last.timeIntervalSince1970 * 1000).rounded()), now: now)
    }

    /// "A refund, a decline, a payment, 1 more" (iPad: "… and 1 more").
    static func skippedSummary(_ skipped: [SkippedNotification]) -> String {
        guard !skipped.isEmpty else { return "None" }
        let named = skipped.prefix(3).map(\.reason.noun)
        let rest = skipped.count - named.count
        var text = named.joined(separator: ", ")
        if rest > 0 { text += isPad ? " and \(rest) more" : ", \(rest) more" }
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

extension String {
    fileprivate var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// Settings › Shortcuts' Notifications, Skipped notifications and Apple Pay taps sections on iOS 27
/// (`iphone-notification-settings`, `ipad-notification-settings`).
struct NotificationShortcutsSections: View {
    @Environment(ShellModel.self) private var shell
    let skipped: [SkippedNotification]
    let apps: [String]

    var body: some View {
        let log = shell.purchaseInbox.notifications
        let now = shell.now()
        CardSection("Notifications") {
            ForEach(NotificationSource.allCases, id: \.self) { source in
                NavigationLink(value: NotificationSettingsText.route(source)) {
                    HStack {
                        Label {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(NotificationSettingsText.title(source))
                                Text(verbatim: NotificationSettingsText.detail(source, apps: apps)).font(.footnote)
                                    .foregroundStyle(PennyColor.secondaryLabel)
                            }
                        } icon: {
                            Image(systemName: NotificationSettingsText.symbol(source))
                        }
                        Spacer(minLength: 8)
                        StatusTime(last: log.lastCapture(source.kind, now: now), now: now)
                    }
                }
                .cardSettingsRow()
                .accessibilityIdentifier("shortcuts.notification.\(source.rawValue)")
            }
        } footer: {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    "With iOS 27, a purchase notification from Wallet or your card's app saves the purchase to your Inbox without asking. Two notifications of the same purchase become one draft."
                )
                if let captureProblem = shell.purchaseInbox.captureProblem {
                    ShortcutsSettingsView.problemText(captureProblem)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("shortcuts.captureProblem")
                }
            }
        }
        Section {
            NavigationLink(value: SettingsRoute.skippedNotifications) {
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Skipped notifications")
                            Text(verbatim: NotificationSettingsText.skippedSummary(skipped)).font(.footnote)
                                .foregroundStyle(PennyColor.secondaryLabel).lineLimit(1)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.circle")
                    }
                    Spacer(minLength: 8)
                    if !skipped.isEmpty {
                        Text("\(skipped.count)").foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
            }
            .cardSettingsRow()
            .accessibilityIdentifier("shortcuts.skipped")
        } footer: {
            Text("Notifications that aren't a purchase. Their text stays on this \(SyncBanner.deviceName).")
        }
        CardSection("Apple Pay taps") {
            NavigationLink(value: SettingsRoute.applePayTaps) {
                HStack {
                    Label("Transaction", systemImage: "creditcard")
                    Spacer(minLength: 8)
                    StatusTime(last: log.lastCapture(.applePay, now: now), now: now)
                }
            }
            .cardSettingsRow()
            .accessibilityIdentifier("shortcuts.taps")
        } footer: {
            EmptyView()
        }
    }
}

/// A source's last capture: a green check and its time, or "Not set up".
private struct StatusTime: View {
    let last: Date?
    let now: Date

    var body: some View {
        HStack(spacing: 5) {
            if let last {
                Image(systemName: "checkmark.circle").foregroundStyle(PennyColor.income).accessibilityHidden(true)
                Text(verbatim: NotificationSettingsText.lastTime(last, now: now))
            } else {
                Text("Not set up")
            }
        }
        .font(.subheadline)
        .foregroundStyle(PennyColor.secondaryLabel)
        .lineLimit(1)
    }
}

/// A source's setup (`iphone-notification-setup-wallet`, `-wealthsimple`, `-other`): its status,
/// the two steps with Open Shortcuts, the action as Shortcuts shows it, and what Penny reads
/// from a sample notification.
struct NotificationSetupView: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.openURL) private var openURL
    let source: NotificationSource
    @State private var apps: [String] = []

    var body: some View {
        let log = shell.purchaseInbox.notifications
        let now = shell.now()
        let app = NotificationSettingsText.appName(source, apps: apps)
        let last = log.lastCapture(source.kind, now: now)
        List {
            Section {
                if source == .other {
                    Label {
                        Text(
                            "**General rules** until Penny knows \(app.map { "\($0)'s" } ?? "the app's") wording: the first amount in the text, and the merchant from the title."
                        )
                        .foregroundStyle(PennyColor.secondaryLabel)
                    } icon: {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(PennyColor.secondaryLabel)
                    }
                    .labelStyle(NoteLabelStyle())
                    .font(.subheadline)
                    .cardSettingsRow()
                } else {
                    steps(app: app)
                }
            } header: {
                HStack(spacing: 6) {
                    if last != nil {
                        Image(systemName: "checkmark.circle").foregroundStyle(PennyColor.income)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: NotificationSettingsText.status(last, now: now))
                }
                .font(.subheadline)
                .foregroundStyle(PennyColor.secondaryLabel)
                .textCase(nil)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("notificationSetup.status")
            }
            if source == .other {
                Section { steps(app: app) }
            }
            Section {
                ActionPreview(source: source, app: app)
            }
            Section {
                ReadsPreview(sample: NotificationSample.of(source, app: app))
                    .listRowInsets(EdgeInsets())
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("notificationSetup.reads")
            } header: {
                Text("What Penny reads").cardSectionHeader()
            }
        }
        .insetGroupedList()
        .background(PennyColor.background)
        .navigationTitle(source == .other ? app ?? "Other apps" : NotificationSettingsText.title(source))
        .toolbarTitleDisplayModeInline()
        .task { apps = log.otherApps(now: now) }
        .accessibilityIdentifier("screen.notificationSetup")
    }

    /// The two steps, with Open Shortcuts for Wallet and Wealthsimple (the Amex card draws none).
    private func steps(app: String?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SetupStep(
                number: 1,
                text:
                    "In Shortcuts, add an automation: **App Notification** from **\(app ?? "the app")**, set to **Run Immediately**."
            )
            SetupStep(
                number: 2,
                text:
                    "Add Penny's **Capture from notification**, and set Title, Subtitle and Body to the notification's own."
            )
            if source != .other {
                PennyButton("Open Shortcuts", systemImage: "square.2.layers.3d", role: .secondary) {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("shortcuts.open")
                .padding(.top, 4)
            }
        }
        .padding(.vertical, 8)
    }
}

/// A note's icon beside its text, aligned to the first line.
private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
            configuration.title.fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A numbered step, as Settings › Shortcuts draws them.
struct SetupStep: View {
    let number: Int
    let text: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)")
                .font(.subheadline.weight(.semibold))
                .frame(width: 28, height: 28)
                .background(PennyColor.fill, in: Circle())
                .accessibilityHidden(true)
            Text(text).font(.body).foregroundStyle(PennyColor.label).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Capture from notification as it looks in Shortcuts: Source, then the notification's Title,
/// Subtitle and Body variables.
private struct ActionPreview: View {
    let source: NotificationSource
    let app: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PennyMark(size: 28)
                Text("Capture from notification").font(.body.weight(.semibold))
                Spacer(minLength: 8)
                Text("Penny").font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            }
            .padding(.vertical, 12)
            row("Source") {
                Text(verbatim: sourceValue).foregroundStyle(PennyColor.tintText)
            }
            ForEach(["Title", "Subtitle", "Body"], id: \.self) { name in
                row(name) {
                    HStack(spacing: 5) {
                        Image(systemName: "bell").foregroundStyle(PennyColor.secondaryLabel)
                        Text(name)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PennyColor.label)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var sourceValue: String {
        switch source {
        case .wallet: "Wallet"
        case .wealthsimple: "Wealthsimple"
        case .other: app.map { "Other app · \($0)" } ?? "Other app"
        }
    }

    private func row<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                Text(title).foregroundStyle(PennyColor.secondaryLabel)
                Spacer(minLength: 8)
                value()
            }
            .frame(minHeight: 40)
            .padding(.vertical, 2)
        }
    }
}

/// A sample notification and what Penny takes from it, with made-up values.
struct NotificationSample {
    struct Field: Hashable {
        let label: String
        let value: String
        let from: String
    }

    let app: String
    let symbol: String
    let isExample: Bool
    let title: String
    let subtitle: String?
    let body: String
    let fields: [Field]

    static func of(_ source: NotificationSource, app: String?) -> NotificationSample {
        switch source {
        case .wallet:
            NotificationSample(
                app: "Wallet", symbol: "wallet.bifold", isExample: false, title: "Sample Card", subtitle: "Sample Cafe",
                body: "$12.34",
                fields: [
                    Field(label: "Card", value: "Sample Card", from: "Title"),
                    Field(label: "Merchant", value: "Sample Cafe", from: "Subtitle"),
                    Field(label: "Amount", value: "$12.34", from: "Body"),
                ])
        case .wealthsimple:
            NotificationSample(
                app: "Wealthsimple", symbol: "bell", isExample: false, title: "SAMPLE CAFE", subtitle: nil,
                body: "You spent $12.34 with your credit card.",
                fields: [
                    Field(label: "Merchant", value: "Sample Cafe", from: "Title"),
                    Field(label: "Amount", value: "$12.34", from: "“You spent”"),
                    Field(label: "Card", value: NotificationCaptureRules.wealthsimpleCard, from: "“credit card”"),
                ])
        case .other:
            NotificationSample(
                app: app ?? "Other app", symbol: "bell", isExample: true, title: "Northside Books", subtitle: nil,
                body: "A charge of $23.50 was made on your card.",
                fields: [
                    Field(label: "Merchant", value: "Northside Books", from: "Title"),
                    Field(label: "Amount", value: "$23.50", from: "First amount"),
                    Field(label: "Card", value: app ?? "Other app", from: "App name"),
                ])
        }
    }
}

private struct ReadsPreview: View {
    let sample: NotificationSample

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: sample.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PennyColor.background)
                        .frame(width: 22, height: 22)
                        .background(
                            PennyColor.secondaryLabel, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(verbatim: sample.app.uppercased()).foregroundStyle(PennyColor.secondaryLabel)
                    if sample.isExample {
                        Text("EXAMPLE").font(.caption.weight(.bold)).foregroundStyle(PennyColor.tintText)
                            .padding(.leading, 6)
                    }
                    Spacer(minLength: 8)
                    Text("now").font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
                }
                .font(.footnote.weight(.semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: sample.title).font(.subheadline.weight(.semibold))
                    if let subtitle = sample.subtitle { Text(verbatim: subtitle).font(.subheadline.weight(.medium)) }
                    Text(verbatim: sample.body).font(.subheadline)
                }
                .foregroundStyle(PennyColor.label)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 10)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(sample.fields.enumerated()), id: \.element) { index, field in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(field.label).font(.caption).foregroundStyle(PennyColor.secondaryLabel)
                        Text(verbatim: field.value).font(.subheadline.weight(.semibold))
                            .foregroundStyle(PennyColor.label)
                        Text(verbatim: field.from).font(.caption).foregroundStyle(PennyColor.secondaryLabel)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 9)
        }
    }
}

/// Settings › Shortcuts › Skipped notifications (`iphone-notification-skipped`,
/// `ipad-notification-skipped`): what wasn't saved, newest first, as Not a purchase and Couldn't
/// read, each with its reason, source, time and the text received. Clear all asks nothing.
struct SkippedNotificationsView: View {
    @Environment(ShellModel.self) private var shell
    @State private var skipped: [SkippedNotification] = []
    @State private var cleared = 0

    var body: some View {
        let notPurchase = skipped.filter(\.reason.isNotAPurchase)
        let unread = skipped.filter { !$0.reason.isNotAPurchase }
        List {
            Section {
                Label {
                    Text(
                        "Notifications Penny didn't save as a purchase. Their text is kept on this \(SyncBanner.deviceName) only, never synced, and cleared after 30 days."
                    )
                    .foregroundStyle(PennyColor.secondaryLabel)
                } icon: {
                    Image(systemName: "lock").foregroundStyle(PennyColor.secondaryLabel)
                }
                .labelStyle(NoteLabelStyle())
                .font(.subheadline)
                .cardSettingsRow()
            }
            if skipped.isEmpty {
                Section {
                    Text("No skipped notifications.").foregroundStyle(PennyColor.secondaryLabel)
                        .cardSettingsRow()
                }
            }
            if !notPurchase.isEmpty {
                CardSection("Not a purchase") {
                    ForEach(notPurchase) { SkippedRow(skip: $0) }
                } footer: {
                    EmptyView()
                }
            }
            if !unread.isEmpty {
                CardSection("Couldn't read") {
                    ForEach(unread) { SkippedRow(skip: $0) }
                } footer: {
                    EmptyView()
                }
            }
        }
        .insetGroupedList()
        .background(PennyColor.background)
        .navigationTitle("Skipped")
        .toolbarTitleDisplayModeInline()
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear all") {
                    shell.purchaseInbox.notifications.clearSkipped(now: shell.now())
                    withAnimation(.snappy) { skipped = [] }
                    cleared += 1
                }
                .foregroundStyle(PennyColor.tintText)
                .disabled(skipped.isEmpty)
                .accessibilityIdentifier("skipped.clearAll")
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: cleared)
        .task { skipped = shell.purchaseInbox.notifications.skippedList(now: shell.now()) }
        .accessibilityIdentifier("screen.skippedNotifications")
    }
}

private struct SkippedRow: View {
    @Environment(ShellModel.self) private var shell
    let skip: SkippedNotification

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: Self.symbol(skip.reason)).foregroundStyle(PennyColor.secondaryLabel)
                    .accessibilityHidden(true)
                Text(skip.reason.title).font(.headline).foregroundStyle(PennyColor.label)
                Spacer(minLength: 8)
                SourceBadge(name: skip.sourceName, source: skip.source.kind)
                Text(verbatim: PurchaseText.listWhen(Int64(skip.at.timeIntervalSince1970 * 1000), now: shell.now()))
                    .font(.footnote).foregroundStyle(PennyColor.secondaryLabel)
            }
            Text(skip.reason.detail).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
            ReceivedText(text: skip.received)
                .padding(.top, 4)
        }
        .padding(.vertical, 6)
        .cardSettingsRow()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("skipped.row.\(skip.id)")
    }

    static func symbol(_ reason: NotificationSkipReason) -> String {
        switch reason {
        case .refund: "arrow.uturn.backward"
        case .declined: "xmark.circle"
        case .payment: "arrow.down"
        case .notPurchase: "info.circle"
        case .noAmount: "exclamationmark.circle"
        }
    }
}

/// Settings › Shortcuts › Apple Pay taps: the Transaction automation's steps, moved off the
/// Shortcuts page on iOS 27 (MAZ-291's `iphone-shortcuts-settings` section).
struct ApplePayTapsView: View {
    @Environment(ShellModel.self) private var shell

    var body: some View {
        List {
            ApplePayStepsSection()
        }
        .insetGroupedList()
        .background(PennyColor.background)
        .navigationTitle("Apple Pay")
        .toolbarTitleDisplayModeInline()
        .accessibilityIdentifier("screen.applePayTaps")
    }
}

/// The Apple Pay automation's steps with Open Shortcuts, and a capture that saved nothing.
struct ApplePayStepsSection: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.openURL) private var openURL

    var body: some View {
        CardSection("Apple Pay") {
            VStack(alignment: .leading, spacing: 14) {
                SetupStep(number: 1, text: "In Shortcuts, open **Automation** and tap **New Automation**.")
                SetupStep(number: 2, text: "Choose **Transaction**, pick your cards and **Run Immediately**.")
                SetupStep(
                    number: 3,
                    text: "Add Penny's **Capture purchase** action. It fills in the merchant, amount and card.")
                PennyButton("Open Shortcuts", systemImage: "square.2.layers.3d", role: .secondary) {
                    if let url = URL(string: "shortcuts://") { openURL(url) }
                }
                .accessibilityIdentifier("shortcuts.open")
                .padding(.top, 4)
            }
            .padding(.vertical, 8)
        } footer: {
            // A stack, so the note stays its own element (a footer's texts read as one).
            VStack(alignment: .leading, spacing: 12) {
                Text("Each tap saves a purchase to your Inbox without asking anything. You review it later.")
                if let captureProblem = shell.purchaseInbox.captureProblem {
                    ShortcutsSettingsView.problemText(captureProblem)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("shortcuts.captureProblem")
                }
            }
        }
    }
}
