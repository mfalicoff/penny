public import Foundation
public import PennyData

/// Siri's Open in Penny (MAZ-298, open-ended questions): the answer Siri showed, kept in memory
/// for a few minutes so Ask opens on the same checked answer instead of asking the model again.
/// Never written anywhere, and forgotten once taken.
@MainActor
public final class AskHandoff {
    public static let shared = AskHandoff()
    static let lifetime: TimeInterval = 600

    private var kept: (question: String, outcome: AskOutcome, at: Date)?

    init() {}

    public func keep(_ question: String, outcome: AskOutcome, now: Date = Date()) {
        kept = (question, outcome, now)
    }

    /// The answer kept for `question`, if it's recent; it's forgotten either way.
    public func take(_ question: String, now: Date = Date()) -> AskOutcome? {
        defer { kept = nil }
        guard let kept, kept.question == question, now.timeIntervalSince(kept.at) < Self.lifetime else { return nil }
        return kept.outcome
    }
}
