import Foundation
import Observation
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI

/// The purchase sheet's two pages (MAZ-291): Split (`iphone-capture-split-shares`,
/// `-personal`, `-percent`, `-amounts`, `ipad-capture-split-*`) and "Receipt, repeat, trip"
/// (`iphone-capture-details`, `-repeat`, `-receipt-inbox`, `ipad-capture-details`). iPhone pushes
/// them inside the purchase sheet; iPad opens them as a form sheet over the Inbox.
enum PurchasePage: String, Identifiable, Hashable {
    case split, details
    var id: String { rawValue }
}

/// What the pages choose, kept while the purchase sheet is open: where it goes and how it's
/// split (`SplitModel`, the Split view every form shares), and the receipt, repeat, trip and note.
@MainActor
@Observable
final class PurchasePagesModel {
    /// Where it goes and how it's split.
    let split: SplitModel

    var frequency: RecurrenceFrequency?
    var receipt: ReceiptReference?
    var tripId: String?
    var note = ""
    @ObservationIgnored var upload: ReceiptUploadModel?

    let item: WirePurchaseInboxItem

    init(item: WirePurchaseInboxItem) {
        self.item = item
        split = SplitModel(amount: item.amount, currency: item.currency, savesHere: true)
    }

    var extras: PurchaseInboxRules.Extras {
        PurchaseInboxRules.Extras(
            split: split.personalSplit, shareInput: split.personalShareInput, frequency: frequency, receipt: receipt,
            tripId: tripId, note: note)
    }
}

/// A choice in a list (Just me, a household, a trip; No trip, a trip): its tile, its name and
/// what it is, and a checkmark when chosen.
struct PurchaseChoiceRow: View {
    let symbol: String
    let title: String
    let detail: String?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                DetailTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).foregroundStyle(PennyColor.label)
                    if let detail {
                        Text(verbatim: detail).font(.subheadline).foregroundStyle(PennyColor.secondaryLabel)
                    }
                }
                Spacer(minLength: 12)
                if selected {
                    Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(PennyColor.tint)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
