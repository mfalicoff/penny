import PennyDomain
import SwiftUI

/// The Repeat choices every form offers: Never, Weekly, Monthly, Yearly, in that order and with
/// those words. Add entry, the Inbox's More details and the shared expense form draw the same
/// control, so a repeat is chosen the same way wherever an expense is added.
struct RepeatPicker: View {
    @Binding var selection: RecurrenceFrequency?
    /// False while editing a repeating expense, which always repeats.
    var offersNever = true

    var body: some View {
        Picker("Repeat", selection: $selection) {
            if offersNever { Text("Never").tag(RecurrenceFrequency?.none) }
            ForEach(RecurrenceFrequency.allCases, id: \.self) { frequency in
                Text(Self.title(frequency)).tag(RecurrenceFrequency?.some(frequency))
            }
        }
    }

    static func title(_ frequency: RecurrenceFrequency) -> String {
        switch frequency {
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }
}
