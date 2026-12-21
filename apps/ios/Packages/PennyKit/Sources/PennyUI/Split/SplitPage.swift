import Foundation
import Observation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// Where an expense goes and how it's split: the one Split view (`iphone-capture-split-shares`,
/// `-personal`, `-percent`, `-amounts`, `ipad-capture-split-*`). The Inbox's purchase sheet,
/// Add entry and the shared expense form all open it, so the choice looks and works the same
/// wherever it is made: Add to (Just me, a household or a shared trip), who paid, and the shares.
///
/// The state behind it, kept while the page's owner is open.
@MainActor
@Observable
final class SplitModel {
    /// What a household's shared expense starts from when it's chosen under Add to.
    struct Seed {
        var date: CalendarDate
        var category: WireSharedCategory
        var title: String
        var accountId: String?
        /// The ledger's currency, and the rate the owner already has for `currency` in it.
        var home: String
        var homeRate: RateChoice?
    }

    /// The total being split, in `currency`'s minor units; nil while the form has no amount yet.
    let amount: Int64?
    /// The currency it was paid in. Shares are typed and shown in it, whatever the household's.
    let currency: String
    /// The Inbox saves from the split itself, so it needs the total in the household's currency
    /// (a rate) before Done. A form saves later and asks for the rate itself.
    let savesHere: Bool

    /// The household or shared trip it goes to; nil for Just me.
    var target: String?
    /// Just me's split: All mine, Equally (a head count), Amount or Percent.
    var personalSplit: Money.SplitMode = .full
    var people = 2
    var personalInput = ""
    /// The shared expense for `target`, its shares typed in the currency paid (converted into the
    /// household's when it's saved or handed to the shared form).
    var shared: SharedExpenseFormModel?
    /// "1 EUR = 1.4612 CAD": the household's currency in the one paid, for the footer.
    var householdRate: RateChoice?
    var loadingTarget = false

    init(amount: Int64?, currency: String, savesHere: Bool = false) {
        self.amount = amount
        self.currency = currency
        self.savesHere = savesHere
    }

    // MARK: Just me

    var personalShareInput: String {
        switch personalSplit {
        case .full: ""
        case .equal: String(people)
        case .amount, .percent: personalInput
        }
    }

    /// Reads a stored personal split (`EntryDraft.split` and its `shareInput`).
    func setPersonal(_ mode: Money.SplitMode, input: String) {
        personalSplit = mode
        switch mode {
        case .full: break
        case .equal: people = Int(input) ?? 2
        case .amount, .percent: personalInput = input
        }
    }

    /// Just me's share, in the currency paid; nil without an amount.
    var personalShare: Result<Int64, LedgerRuleError>? {
        guard let amount else { return nil }
        return Result { () throws(LedgerRuleError) -> Int64 in
            try EntryDraft.share(total: amount, currency: currency, mode: personalSplit, input: personalShareInput)
        }
    }

    // MARK: Shared, in the currency paid

    /// The shared draft as the page shows it: the amount in the currency paid, so the shares read
    /// as paid ($21.67 of $54.18), whatever the household's currency.
    var paidDraft: SharedExpenseDraft? {
        guard var draft = shared?.draft else { return nil }
        draft.currency = currency
        draft.setPaidCurrency(nil)
        draft.amountText = amount.map { SharedExpenseDraft.amountText($0, currency: currency) } ?? ""
        return draft
    }

    var participants: [WireHouseholdMember] { shared?.participants ?? [] }

    var paidPreview: Result<[SharedShare], SharedExpenseDraft.Problem>? {
        paidDraft?.preview(participants: participants)
    }

    /// Your share, as paid.
    var paidViewerShare: Int64? {
        guard let me = shared?.viewerId, case .success(let shares)? = paidPreview else { return nil }
        return shares.first { $0.userId == me }?.amountCents ?? 0
    }

    func switchMode(_ mode: SharedSplitMode) {
        guard var draft = paidDraft, let shared else { return }
        draft.switchMode(mode, participants: participants)
        shared.draft.mode = draft.mode
        shared.draft.exactTexts = draft.exactTexts
        shared.draft.percentTexts = draft.percentTexts
    }

    /// Whether Done can close the page: Just me's split works, or the shares add up. Without an
    /// amount yet only the choices that need none pass (All mine, a head count, an equal split).
    var isValid: Bool {
        if target == nil {
            guard let personalShare else { return personalSplit == .full || personalSplit == .equal }
            return (try? personalShare.get()) != nil
        }
        guard let shared else { return false }
        guard amount != nil else { return !savesHere && shared.draft.mode == .equal }
        guard case .success? = paidPreview else { return false }
        return !savesHere || shared.draft.totalCents != nil
    }

    // MARK: Choosing where it goes

    /// Where it goes (nil: Just me). A household's shared expense starts paid by you, split
    /// equally, in the currency paid: in a household with another currency it's converted at the
    /// day's rate (contract 2.6.0), with the amount as paid and the rate kept on the expense. The
    /// owner's own rate applies when the household uses the ledger's currency and the server has
    /// none.
    func choose(_ id: String?, seed: Seed, shell: ShellModel) {
        withAnimation(.snappy(duration: 0.2)) { target = id }
        guard let id, let model = shell.households.model(for: id) else {
            shared = nil
            householdRate = nil
            loadingTarget = false
            return
        }
        if shared?.draft.householdId == id { return }
        shared = nil
        householdRate = nil
        loadingTarget = true
        Task {
            defer { if target == id { loadingTarget = false } }
            if model.detail == nil { await model.refresh() }
            guard target == id, let household = model.household, let me = model.people.meId else { return }
            var draft = SharedExpenseDraft(householdId: id, payerId: me, today: seed.date, category: seed.category)
            draft.currency = household.currency
            var rate: RateChoice?
            if household.currency != currency {
                draft.setPaidCurrency(currency)
                if case .found(let choice, _) = await shell.rates.lookup(
                    currency, base: household.currency, date: seed.date)
                {
                    draft.applyRate(choice)
                } else if household.currency == seed.home, let homeRate = seed.homeRate {
                    draft.applyRate(homeRate)
                }
                if case .found(let choice, _) = await shell.rates.lookup(
                    household.currency, base: currency, date: seed.date)
                {
                    rate = choice
                }
            }
            draft.amountText = amount.map { SharedExpenseDraft.amountText($0, currency: currency) } ?? ""
            draft.title = seed.title
            draft.accountId = seed.accountId
            draft.focus = nil
            guard target == id else { return }
            householdRate = rate
            withAnimation(.snappy(duration: 0.2)) {
                shared = SharedExpenseFormModel(draft: draft, household: model)
            }
        }
    }

    /// Opens on a shared expense that is already being written (the shared form): its household,
    /// who paid and the shares as they stand, amounts shown as paid.
    func adopt(_ draft: SharedExpenseDraft, household: HouseholdModel) {
        var copy = draft
        copy.focus = nil
        if copy.mode == .exact, let amount, let total = copy.totalCents, let code = copy.householdCurrency {
            copy.exactTexts = Self.rescaled(copy.exactTexts, from: code, total: total, to: currency, total: amount)
        }
        target = draft.householdId
        shared = SharedExpenseFormModel(draft: copy, household: household)
    }

    /// Amounts typed in one currency as the same shares of `next` in another, adding up to it
    /// exactly (`PurchaseInboxRules.householdShares`). Text that isn't an amount stays as typed.
    static func rescaled(
        _ texts: [String: String], from: String, total: Int64, to: String, total next: Int64
    ) -> [String: String] {
        guard total != next || from != to else { return texts }
        var cents: [String: Int64] = [:]
        for (id, text) in texts {
            if text.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard let value = try? Currencies.parseAmount(text, currency: from) else { return texts }
            cents[id] = value
        }
        guard cents.values.reduce(0, +) == total else { return texts }
        return PurchaseInboxRules.householdShares(cents, paidTotal: total, householdTotal: next)
            .mapValues { SharedExpenseDraft.amountText($0, currency: to) }
    }

    /// The shared draft for the household's books: amounts typed as paid become amounts in the
    /// household's currency, adding up to the expense's total there. Nil for Just me.
    var householdDraft: SharedExpenseDraft? {
        guard target != nil, var draft = shared?.draft else { return nil }
        if draft.mode == .exact, case .success(let shares)? = paidPreview, let amount,
            let householdTotal = draft.totalCents
        {
            let paid = Dictionary(uniqueKeysWithValues: shares.map { ($0.userId, $0.amountCents) })
            let converted = PurchaseInboxRules.householdShares(
                paid, paidTotal: amount, householdTotal: householdTotal)
            let code = draft.householdCurrency
            draft.exactTexts = converted.mapValues { SharedExpenseDraft.amountText($0, currency: code) }
        }
        return draft
    }

    /// Before saving from the split itself (the Inbox): the shares go in as `householdDraft` has them.
    func prepareSharedForSave() {
        guard let shared, let draft = householdDraft else { return }
        shared.draft.exactTexts = draft.exactTexts
    }

    /// After a save was refused: the typed amounts come back as paid.
    func restorePaidShares(_ paid: [String: String]) {
        shared?.draft.exactTexts = paid
    }
}

// MARK: Split

struct SplitPage: View {
    @Environment(ShellModel.self) private var shell
    @Environment(\.dismiss) private var dismiss
    @Bindable var split: SplitModel
    /// The households and shared trips it can go to, households first (`SplitText.ordered`).
    let households: [WireHousehold]
    /// Whether where it goes can be chosen. Off for an expense that already belongs to a
    /// household (an edit): only who paid and the shares.
    var showsAddTo = true
    let subtitle: String
    let twoColumn: Bool
    /// Set where the page is a sheet of its own (the forms): closes it without applying.
    var cancel: (() -> Void)?
    let choose: (String?) -> Void
    let done: () -> Void
    @FocusState private var focused: String?

    var body: some View {
        ScrollView {
            Group {
                if twoColumn {
                    HStack(alignment: .top, spacing: 24) {
                        VStack(alignment: .leading, spacing: 18) {
                            if showsAddTo { addTo }
                            paidBy
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                        VStack(alignment: .leading, spacing: 18) { splitSection }
                            .frame(maxWidth: .infinity, alignment: .top)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        if showsAddTo { addTo }
                        paidBy
                        splitSection
                    }
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
            .animation(.snappy(duration: 0.2), value: split.target)
            // A tap outside a share closes the keyboard.
            .contentShape(Rectangle())
            .onTapGesture { focused = nil }
        }
        .background(PennyColor.background)
        .scrollDismissesKeyboard(.immediately)
        .navigationTitle("Split")
        .navigationSubtitle(subtitle)
        .toolbarTitleDisplayModeInline()
        .navigationBarBackButtonHidden(twoColumn)
        .toolbar {
            if let cancel {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { cancel() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("split.cancel")
                }
            } else if twoColumn {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", systemImage: "chevron.left") { dismiss() }
                        .neutralToolbarGlyph()
                        .accessibilityIdentifier("split.back")
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", systemImage: "checkmark") { done() }
                    .buttonStyle(.borderedProminent)
                    .tint(PennyColor.tint)
                    .disabled(!split.isValid)
                    .accessibilityIdentifier("split.done")
            }
        }
        .pennySolidBars()
        .sensoryFeedback(.selection, trigger: split.target)
        .sensoryFeedback(.selection, trigger: split.shared?.draft.payerId)
        .sensoryFeedback(.selection, trigger: split.people)
        .accessibilityIdentifier("screen.split")
    }

    // MARK: Add to

    private var addTo: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add to").cardSectionHeader().padding(.horizontal, 4)
            DetailCard {
                PurchaseChoiceRow(
                    symbol: "person.badge.plus", title: "Just me", detail: "Only in your spending",
                    selected: split.target == nil
                ) { choose(nil) }
                .accessibilityIdentifier("split.justMe")
                ForEach(households, id: \.id) { target in
                    PurchaseChoiceRow(
                        symbol: target.trip == nil ? "person.2" : "airplane", title: target.name,
                        detail: SplitText.targetDetail(target, people: shell.households.model(for: target.id)),
                        selected: split.target == target.id
                    ) { choose(target.id) }
                    .accessibilityIdentifier("split.household.\(target.id)")
                }
            }
        }
    }

    // MARK: Paid by

    @ViewBuilder private var paidBy: some View {
        if let shared = split.shared, split.target != nil {
            let people = shared.household.people
            VStack(alignment: .leading, spacing: 8) {
                Text("Paid by").cardSectionHeader().padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(split.participants) { member in
                            let chosen = shared.draft.payerId == member.userId
                            Button {
                                withAnimation(.snappy(duration: 0.2)) {
                                    shared.draft.choosePayer(member.userId, viewerId: shared.viewerId)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Monogram(face: people.face(member.userId))
                                    Text(member.userId == shared.viewerId ? "You" : people.name(member.userId))
                                        .lineLimit(1)
                                }
                                .font(.body.weight(.semibold))
                                .padding(.leading, 4)
                                .padding(.trailing, 14)
                                .frame(minHeight: Metrics.minTouchTarget)
                                .foregroundStyle(chosen ? PennyColor.surface : PennyColor.label)
                                .background(chosen ? PennyColor.label : PennyColor.fill, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                            .accessibilityLabel("Paid by \(people.name(member.userId))")
                            .accessibilityIdentifier("split.paidBy.\(member.userId)")
                        }
                    }
                }
                .scrollClipDisabled()
            }
        } else if split.loadingTarget {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    // MARK: Split

    @ViewBuilder private var splitSection: some View {
        if split.target == nil {
            personalSplit
        } else if let shared = split.shared {
            sharedSplit(shared)
        }
    }

    @ViewBuilder private var personalSplit: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Split").cardSectionHeader().padding(.horizontal, 4)
            Picker("Split", selection: $split.personalSplit.animation(.snappy(duration: 0.2))) {
                Text("All mine").tag(Money.SplitMode.full)
                Text("Equally").tag(Money.SplitMode.equal)
                Text("Amount").tag(Money.SplitMode.amount)
                Text("Percent").tag(Money.SplitMode.percent)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityIdentifier("split.mode")
        }
        switch split.personalSplit {
        case .full: EmptyView()
        case .equal:
            HStack {
                Text("People, including you")
                Spacer(minLength: 8)
                PeopleCounter(count: $split.people)
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.vertical, 10)
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
            .accessibilityIdentifier("split.people")
        case .amount, .percent:
            HStack {
                Text(split.personalSplit == .amount ? "Your share" : "Your percentage")
                Spacer()
                TextField(
                    split.personalSplit == .amount
                        ? AmountInput.placeholder(minorUnits: Currencies.info(split.currency)?.minorUnits ?? 2) : "50",
                    text: $split.personalInput
                )
                .decimalEntry()
                .multilineTextAlignment(.trailing)
                .font(.title3.weight(.semibold).monospacedDigit())
                .focused($focused, equals: "personal")
                .accessibilityIdentifier("split.input")
                if split.personalSplit == .percent { Text("%") }
            }
            .padding(16)
            .background(PennyColor.surface, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        }
        switch split.personalShare {
        case nil:
            yourShare(nil, currency: split.currency)
            footnote(SplitText.amountFirst)
        case .success(let share)?:
            yourShare(share, currency: split.currency)
            footnote(SplitText.personalNote(split, share: share))
        case .failure(let error)?:
            yourShare(nil, currency: split.currency)
            Text(error.message).font(.footnote).foregroundStyle(PennyColor.danger).padding(.horizontal, 4)
                .accessibilityIdentifier("split.error")
        }
    }

    @ViewBuilder
    private func sharedSplit(_ shared: SharedExpenseFormModel) -> some View {
        let mode = shared.draft.mode
        let preview = split.paidPreview
        VStack(alignment: .leading, spacing: 8) {
            Text("Split").cardSectionHeader().padding(.horizontal, 4)
            Picker(
                "Split",
                selection: Binding(get: { shared.draft.mode }, set: { split.switchMode($0) })
            ) {
                Text("Equally").tag(SharedSplitMode.equal)
                Text("Amounts").tag(SharedSplitMode.exact)
                Text("Percent").tag(SharedSplitMode.percent)
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
            .accessibilityIdentifier("split.sharedMode")
        }
        DetailCard {
            ForEach(split.participants) { member in
                shareRow(member, shared: shared, preview: preview)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("split.member.\(member.userId)")
            }
        }
        if mode != .equal { addsUp(preview, mode: mode) }
        if mode == .equal || (try? preview?.get()) != nil {
            yourShare(split.paidViewerShare, currency: split.currency)
        }
        if split.amount == nil {
            footnote(SplitText.amountFirst)
        } else if case .success? = preview, let household = shared.household.household,
            shared.draft.totalCents != nil || !split.savesHere
        {
            footnote(SplitText.sharedNote(split, shared: shared, household: household))
        } else if split.savesHere, shared.draft.totalCents == nil, let household = shared.household.household {
            footnote(SplitText.noRate(split.currency, household: household))
        }
        if let failure = shared.failure {
            Text(failure.message).font(.footnote).foregroundStyle(PennyColor.danger).padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private func shareRow(
        _ member: WireHouseholdMember, shared: SharedExpenseFormModel,
        preview: Result<[SharedShare], SharedExpenseDraft.Problem>?
    ) -> some View {
        let people = shared.household.people
        let share = (try? preview?.get())?.first { $0.userId == member.userId }?.amountCents
        let money = share.map { MoneyFormat.amount($0, currency: split.currency) }
        HStack(spacing: 12) {
            Monogram(face: people.face(member.userId))
            Text(member.userId == shared.viewerId ? "You" : people.name(member.userId)).lineLimit(1)
            Spacer(minLength: 8)
            switch shared.draft.mode {
            case .equal:
                Text(money ?? "—").font(.body.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
            case .exact:
                shareField(
                    text: Binding(
                        get: { shared.draft.exactTexts[member.userId] ?? "" },
                        set: { shared.draft.exactTexts[member.userId] = $0 }),
                    id: member.userId, prefix: CurrencyText.symbol(split.currency, home: split.currency),
                    suffix: nil, width: 120,
                    label: "\(people.name(member.userId))'s share")
            case .percent:
                shareField(
                    text: Binding(
                        get: { shared.draft.percentTexts[member.userId] ?? "" },
                        set: { shared.draft.percentTexts[member.userId] = $0 }),
                    id: member.userId, prefix: nil, suffix: "%", width: 92,
                    label: "\(people.name(member.userId))'s percentage")
                Text(money ?? "")
                    .font(.body.monospacedDigit())
                    .foregroundStyle(PennyColor.secondaryLabel)
                    .frame(minWidth: 72, alignment: .trailing)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 60)
    }

    private func shareField(
        text: Binding<String>, id: String, prefix: String?, suffix: String?, width: Double, label: String
    ) -> some View {
        HStack(spacing: 2) {
            if let prefix { Text(prefix) }
            TextField("0", text: text)
                .decimalEntry()
                .multilineTextAlignment(.trailing)
                .focused($focused, equals: id)
                .fixedSize()
                .accessibilityLabel(label)
                .accessibilityIdentifier("split.field.\(id)")
            if let suffix { Text(suffix).foregroundStyle(PennyColor.secondaryLabel) }
        }
        .font(.body.weight(.semibold).monospacedDigit())
        .padding(.horizontal, 12)
        .frame(minWidth: width, minHeight: 40, alignment: .trailing)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            if focused == id {
                RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(PennyColor.tint, lineWidth: 1.5)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = id }
    }

    /// "Shares · $50.00 of $54.18" with the "$4.18 left to assign" banner, or, on iPad, the
    /// passing state "$54.18 of $54.18 ✓ Adds up".
    @ViewBuilder
    private func addsUp(_ preview: Result<[SharedShare], SharedExpenseDraft.Problem>?, mode: SharedSplitMode)
        -> some View
    {
        let state = SplitText.sum(split, mode: mode)
        if case .failure(let problem)? = preview, let state,
            let left = SplitText.left(problem, currency: split.currency)
        {
            HStack {
                Text("Shares")
                Spacer()
                Text(state).monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.horizontal, 16)
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").accessibilityHidden(true)
                Text(left).font(.body.weight(.semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(PennyColor.danger)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(
                PennyColor.danger.opacity(0.12),
                in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous)
            )
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("split.leftToAssign")
            .transition(.opacity.combined(with: .move(edge: .top)))
            footnote(SplitText.mustAddUp(split, mode: mode))
        } else if twoColumn, case .success? = preview, let state {
            HStack {
                Text(state).monospacedDigit().foregroundStyle(PennyColor.secondaryLabel)
                Spacer()
                Label("Adds up", systemImage: "checkmark")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(PennyColor.income)
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("split.addsUp")
        }
    }

    private func yourShare(_ share: Int64?, currency: String) -> some View {
        HStack {
            Text(
                "Your share \(Text("· in your spending").font(.subheadline).foregroundStyle(PennyColor.secondaryLabel))"
            )
            Spacer()
            Text(share.map { MoneyFormat.amount($0, currency: currency) } ?? "—")
                .font(.title2.weight(.bold).monospacedDigit())
                .contentTransition(.numericText())
                .animation(.snappy, value: share)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(PennyColor.fill, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("split.share")
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(PennyColor.secondaryLabel)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentTransition(.opacity)
            .accessibilityIdentifier("split.note")
    }
}

/// The Split page's words.
enum SplitText {
    /// Households first, then shared trips, as the cards list them; each kept in the server's order.
    static func ordered(_ households: [WireHousehold]) -> [WireHousehold] {
        households.filter { $0.trip == nil } + households.filter { $0.trip != nil }
    }

    /// "Household · You and Jo · CAD", "Shared trip · Nov 12–19 · 4 people · EUR".
    @MainActor
    static func targetDetail(_ household: WireHousehold, people model: HouseholdModel?) -> String {
        let kind = household.trip == nil ? "Household" : "Shared trip"
        return "\(kind) · \(targetPeople(household, people: model)) · \(household.currency)"
    }

    /// Who a household or shared trip is: "You and Jo", "Nov 12–19 · 4 people". The middle of
    /// `targetDetail`, and the whole line where the list is short (the purchase sheet's Split with).
    @MainActor
    static func targetPeople(_ household: WireHousehold, people model: HouseholdModel?) -> String {
        if let trip = household.trip {
            let people = household.memberCount == 1 ? "1 person" : "\(household.memberCount) people"
            return "\(PurchaseText.tripDates(trip)) · \(people)"
        }
        guard let model, model.detail != nil else {
            return household.memberCount == 2 ? "You and 1 other" : "You and \(household.memberCount - 1) others"
        }
        let others = model.people.current.filter { $0.userId != model.people.meId }
            .map { model.people.name($0.userId) }
        return others.isEmpty ? "Just you" : "You and \(ListFormatter.localizedString(byJoining: others))"
    }

    /// What is being split, under the title: its name and total, whichever are known
    /// ("Dinner with friends · $74.40").
    static func subtitle(title: String, total: Int64?, currency: String) -> String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return [name.isEmpty ? nil : name, total.map { MoneyFormat.amount($0, currency: currency) }]
            .compactMap(\.self).joined(separator: " · ")
    }

    /// Before the form has an amount: nothing to split yet.
    static let amountFirst = "Enter the amount first."

    /// Under Just me: what counts toward your spending.
    @MainActor
    static func personalNote(_ split: SplitModel, share: Int64) -> String {
        let total = MoneyFormat.amount(split.amount ?? 0, currency: split.currency)
        switch split.personalSplit {
        case .full: return "All of it counts toward your spending."
        case .equal:
            return "Split \(split.people) ways with people outside Penny. Only your share counts toward your "
                + "spending; the \(total) total stays on the entry."
        case .amount, .percent:
            return "Only your share counts toward your spending; the \(total) total stays on the entry."
        }
    }

    /// "Shares · $50.00 of $54.18", "80% of 100%".
    @MainActor
    static func sum(_ split: SplitModel, mode: SharedSplitMode) -> String? {
        guard let draft = split.paidDraft else { return nil }
        let ids = split.participants.map(\.userId)
        switch mode {
        case .equal: return nil
        case .exact:
            var sum: Int64 = 0
            for id in ids {
                let text = (draft.exactTexts[id] ?? "").trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard let cents = try? Currencies.parseAmount(text, currency: split.currency) else { return nil }
                sum += cents
            }
            return
                "\(MoneyFormat.amount(sum, currency: split.currency)) of \(MoneyFormat.amount(split.amount ?? 0, currency: split.currency))"
        case .percent:
            var sum: Int64 = 0
            for id in ids {
                let text = (draft.percentTexts[id] ?? "").trimmingCharacters(in: .whitespaces)
                if text.isEmpty { continue }
                guard let points = HouseholdSplit.basisPoints(text) else { return nil }
                sum += points
            }
            return "\(HouseholdSplit.percentText(sum))% of 100%"
        }
    }

    /// "$4.18 left to assign", "$1.00 too much", "20% left to assign".
    static func left(_ problem: SharedExpenseDraft.Problem, currency: String) -> String? {
        switch problem {
        case .exactRemaining(let left) where left > 0:
            "\(MoneyFormat.amount(left, currency: currency)) left to assign"
        case .exactRemaining(let left): "\(MoneyFormat.amount(-left, currency: currency)) too much"
        case .percentRemaining(let left) where left > 0: "\(HouseholdSplit.percentText(left))% left to assign"
        case .percentRemaining(let left): "\(HouseholdSplit.percentText(-left))% too much"
        default: nil
        }
    }

    @MainActor
    static func mustAddUp(_ split: SplitModel, mode: SharedSplitMode) -> String {
        mode == .percent
            ? "The percentages have to add up to 100%. Done stays off until they do."
            : "The shares have to add up to \(MoneyFormat.amount(split.amount ?? 0, currency: split.currency)). Done stays off until they do."
    }

    static func noRate(_ currency: String, household: WireHousehold) -> String {
        "Penny has no \(currency) to \(household.currency) rate for this day yet, so it can't be added to "
            + "\(household.name). Try again when you're online, or add it just for you."
    }

    /// The footer under a shared split: who owes whom, and, in another currency, what it counts as
    /// in the household's balances.
    @MainActor
    static func sharedNote(_ split: SplitModel, shared: SharedExpenseFormModel, household: WireHousehold)
        -> String
    {
        let people = shared.household.people
        let me = shared.viewerId
        let payer = shared.draft.payerId
        let others = split.participants.filter { $0.userId != me }
        let foreign = household.currency != split.currency
        // What's owed, in the household's currency when it differs (balances are kept in it).
        let householdShares = (try? shared.draft.preview(participants: split.participants).get()) ?? []
        let paidShares = (try? split.paidPreview?.get()) ?? []
        let shares = foreign ? householdShares : paidShares
        let currency = foreign ? household.currency : split.currency
        func share(_ id: String?) -> Int64 { shares.first { $0.userId == id }?.amountCents ?? 0 }
        func money(_ amount: Int64) -> String { MoneyFormat.amount(amount, currency: currency) }
        var owes: String?
        if payer == me {
            let owing = others.filter { share($0.userId) > 0 }
            let owed = owing.reduce(Int64(0)) { $0 + share($1.userId) }
            if owing.count == 1 {
                owes = "\(people.name(owing[0].userId)) owes you \(money(owed))"
            } else if owing.count > 1 {
                let names = ListFormatter.localizedString(byJoining: owing.map { people.name($0.userId) })
                owes = "\(names) owe you \(money(owed)) between them"
            }
        } else if share(me) > 0 {
            owes = "You owe \(people.name(payer)) \(money(share(me)))"
        }
        if foreign, let total = shared.draft.totalCents {
            var sentence =
                "Recorded in \(split.currency), as you paid. In \(household.name)'s balances it counts as "
                + MoneyFormat.amount(total, currency: household.currency)
            if let rate = split.householdRate {
                sentence +=
                    " (\(CurrencyText.rateLine(household.currency, rate: rate.rate, home: split.currency))"
                    + (rate.date.map { ", \(CurrencyText.day($0)))" } ?? ")")
            }
            if let owes {
                let lowered = owes.hasPrefix("You owe") ? "you owe" + owes.dropFirst("You owe".count) : owes
                return "\(sentence), so \(lowered)."
            }
            return "\(sentence)."
        }
        let everyone = others.count == 1 ? "both of you" : "everyone in it"
        let added = "The expense is added to \(household.name) for \(everyone)."
        guard let owes else { return added }
        return "\(owes). \(added)"
    }
}
