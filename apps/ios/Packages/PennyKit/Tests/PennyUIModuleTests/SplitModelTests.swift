import PennyData
import PennyDomain
import Testing

@testable import PennyUI

/// The one Split view's state (`SplitModel`): Just me's split with and without an amount, and
/// shares typed in one currency carried into another. Made-up ids and amounts only.
@Suite("Split model")
@MainActor
struct SplitModelTests {
    @Test("whenTheFormHasNoAmountYet_Split_ShouldAllowOnlyChoicesThatNeedNone")
    func withoutAnAmount() {
        let split = SplitModel(amount: nil, currency: "CAD")
        #expect(split.personalShare == nil)
        #expect(split.isValid, "All mine needs no amount")
        split.personalSplit = .equal
        #expect(split.isValid, "a head count needs no amount")
        split.personalSplit = .amount
        split.personalInput = "10"
        #expect(!split.isValid, "a typed share can't be checked without a total")
        // A household can't be confirmed before its people have loaded.
        split.target = "h-1"
        #expect(!split.isValid)
        #expect(split.householdDraft == nil)
    }

    @Test("whenAStoredPersonalSplitIsRead_Split_ShouldShowItAndWriteItBackUnchanged")
    func storedPersonalSplit() throws {
        let split = SplitModel(amount: 7440, currency: "CAD")
        split.setPersonal(.equal, input: "3")
        #expect(split.people == 3)
        #expect(split.personalShareInput == "3")
        #expect(try split.personalShare?.get() == 2480)
        split.setPersonal(.percent, input: "25")
        #expect(split.personalShareInput == "25")
        #expect(try split.personalShare?.get() == 1860)
        #expect(split.isValid)
    }

    @Test("whenTheShareIsMoreThanTheTotal_Split_ShouldRefuseAndKeepDoneOff")
    func shareOverTheTotal() {
        let split = SplitModel(amount: 1000, currency: "CAD")
        split.setPersonal(.amount, input: "10.01")
        #expect(throws: LedgerRuleError.shareExceedsTotal) { try split.personalShare?.get() }
        #expect(!split.isValid)
        // A head count that isn't a number falls back to two people.
        split.setPersonal(.equal, input: "many")
        #expect(split.people == 2)
        #expect(split.isValid)
    }

    @Test("whenSharesMoveToAnotherCurrency_Rescaled_ShouldAddUpToTheNewTotal")
    func rescaled() {
        // $54.18 paid, €37.08 in the trip's books: 20.00 / 34.18 keep their proportions.
        let texts = SplitModel.rescaled(
            ["a": "20.00", "b": "34.18"], from: "CAD", total: 5418, to: "EUR", total: 3708)
        let cents = texts.compactMapValues { try? Currencies.parseAmount($0, currency: "EUR") }
        #expect(cents.values.reduce(0, +) == 3708)
        #expect(cents["a"] == 1369)
        // The same currency and total: as typed.
        #expect(
            SplitModel.rescaled(["a": "20", "b": "34.18"], from: "CAD", total: 5418, to: "CAD", total: 5418)
                == ["a": "20", "b": "34.18"])
    }

    @Test("whenSharesDontAddUpOrArentAmounts_Rescaled_ShouldLeaveThemAsTyped")
    func rescaledKeepsWhatItCantRead() {
        let short = ["a": "20.00", "b": "30.00"]
        #expect(SplitModel.rescaled(short, from: "CAD", total: 5418, to: "EUR", total: 3708) == short)
        let words = ["a": "half", "b": "34.18"]
        #expect(SplitModel.rescaled(words, from: "CAD", total: 5418, to: "EUR", total: 3708) == words)
    }
}
