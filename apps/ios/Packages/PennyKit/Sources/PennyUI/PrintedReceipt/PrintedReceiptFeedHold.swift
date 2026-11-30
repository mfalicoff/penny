public import SwiftUI

extension EnvironmentValues {
    /// Test captures only: holds the printed receipt's paper feed at this fraction (0...1), not
    /// torn yet, so the printing moment's card can be captured with animations off. Nil in the app.
    @Entry public var pennyReceiptFeedHold: CGFloat? = nil
}
