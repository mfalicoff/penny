import PennyData
import PennyDomain

extension ShellModel {
    /// Opens a deep link or an opened notification. A notification's household opens on the
    /// month it names (MAZ-79): the household page then keeps that month instead of following
    /// the calendar, and its Back path is the Shared tab (and the household, from an expense).
    func open(_ link: DeepLink) {
        if link == .quickAdd { addEntryQuick = true }
        // Ask Penny (MAZ-298): the snippet's Show in Activity, or Penny opened on the suggestions.
        switch link {
        case .activityFilters(let filters):
            ask.reset()
            activitySelection = nil
            activityFilters = filters
        case .ask:
            ask.reset()
            ask.toggle(&activityFilters)
        case .askQuestion(let question):
            // Siri's answer, as it was checked, when it's still here; otherwise asked again.
            ask.reset()
            activitySelection = nil
            askFigure = nil
            if let outcome = AskHandoff.shared.take(question) {
                ask.show(question, outcome: outcome, filters: &activityFilters)
            } else {
                ask.toggle(&activityFilters)
                ask.text = question
                submitAsk()
            }
        default: break
        }
        if case .householdMonth(let household, let month, _) = link,
            let model = households.model(for: household)
        {
            model.open(month: month, current: MonthKey(today))
            // Already open (the same page stays on screen): read it again, since something changed.
            if model.detail != nil { Task { await model.refresh() } }
        }
        navigate { $0.open(link) }
    }
}
