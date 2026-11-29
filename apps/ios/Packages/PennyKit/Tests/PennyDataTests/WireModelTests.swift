import Foundation
import PennyContracts
import PennyData
import PennyDomain
import Testing

@Suite("Wire models")
struct WireModelTests {
    static func entry(kind: String, total: String) -> String {
        """
        {"id":"e","title":"t","kind":"\(kind)","total":\(total),"share":0,"categoryId":"c",
        "date":"2026-01-01","note":""}
        """
    }

    @Test("whenFixtureLedger_WireLedger_ShouldRoundTripWithoutLoss")
    func ledgerRoundTrips() throws {
        let data = try APIFixtures.member("search-cases.json", "ledger")
        let ledger = try JSONDecoder().decode(WireLedger.self, from: data)
        let again = try JSONDecoder().decode(WireLedger.self, from: JSONEncoder().encode(ledger))
        #expect(again == ledger)
        #expect(ledger.version == 4)
        #expect(ledger.transactions.first?.total == 1000)
        #expect(ledger.transactions.first?.share == 500)
    }

    @Test("whenFixtureLedger_DomainLedger_ShouldMapVersionFour")
    func fixtureLedgerMaps() throws {
        let wire = try JSONDecoder().decode(WireLedger.self, from: APIFixtures.member("search-cases.json", "ledger"))
        let ledger = try PennyDomain.Ledger(wire: wire)
        #expect(ledger.transactions.count == wire.transactions.count)
    }

    @Test("whenLedgerVersionIsNotFour_DomainLedger_ShouldRefuseIt", arguments: [0, 1, 2, 3, 5])
    func otherVersionsRefused(version: Int) throws {
        var wire = try JSONDecoder().decode(WireLedger.self, from: APIFixtures.member("search-cases.json", "ledger"))
        wire.version = version
        #expect(throws: LedgerMappingError.unsupportedVersion(version)) { try PennyDomain.Ledger(wire: wire) }
    }

    @Test("whenARuleHasNoAnchorDay_DomainLedger_ShouldRefuseIt")
    func missingAnchorDayRefused() throws {
        let wire = WireLedger(
            version: 4, currency: "CAD", categories: [], transactions: [],
            recurring: [
                WireRecurring(
                    id: "r", title: "Rent", kind: .expense, total: 1000, share: 1000, categoryId: "home",
                    date: "2026-01-01", note: "", frequency: "monthly", nextDate: "2026-02-01", active: true)
            ])
        #expect(throws: LedgerMappingError.invalidValue(field: "recurring.anchorDay", value: "missing")) {
            try PennyDomain.Ledger(wire: wire)
        }
    }

    @Test("whenDateAndMoney_WireEntry_ShouldKeepDateStringAndIntegerCents")
    func preservesDateAndCents() throws {
        let json = """
            {"id":"e1","title":"Rent","kind":"expense","total":99999999999,"share":0,"categoryId":"c",
             "date":"2026-02-28","note":""}
            """
        let entry = try JSONDecoder().decode(WireEntry.self, from: Data(json.utf8))
        #expect(entry.total == 99_999_999_999)
        #expect(entry.date == "2026-02-28")
        #expect(entry.accountId == nil)
        let object = try APIFixtures.object(JSONEncoder().encode(entry))
        #expect(object["accountId"] == nil)
        #expect(object["date"] as? String == "2026-02-28")
    }

    @Test(
        "whenMalformedEntry_WireEntry_ShouldFailToDecode",
        arguments: [
            WireModelTests.entry(kind: "refund", total: "1"),
            WireModelTests.entry(kind: "expense", total: "1.5"),
            WireModelTests.entry(kind: "expense", total: "\"10\""),
            #"{"id":"e","title":"t","kind":"expense","total":1,"share":0,"date":"2026-01-01","note":""}"#,
        ])
    func malformedEntry(json: String) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(WireEntry.self, from: Data(json.utf8)) }
    }

    @Test("whenUnknownMembers_WireEntry_ShouldIgnoreThemForForwardCompatibility")
    func ignoresUnknownMembers() throws {
        let json = """
            {"id":"e","title":"t","kind":"income","total":1,"share":0,"categoryId":"c",
             "date":"2026-01-01","note":"","future":{"a":1}}
            """
        #expect(try JSONDecoder().decode(WireEntry.self, from: Data(json.utf8)).kind == .income)
    }

    @Test("whenSharedFixtureResponse_SearchResponse_ShouldDecodeAndRoundTrip")
    func searchResponseFixture() throws {
        let data = try APIFixtures.member("search-cases.json", "response")
        let response = try JSONDecoder().decode(SearchResponse.self, from: data)
        #expect(response.version == 1)
        #expect(response.totalCount == 1)
        #expect(response.nextCursor == nil)
        let item = try #require(response.items.first)
        #expect(item.key == "personal:a")
        #expect(item.match == .meaning)
        #expect(item.source == .personal)
        let again = try JSONDecoder().decode(SearchResponse.self, from: JSONEncoder().encode(response))
        #expect(again == response)
    }

    @Test("whenSharedSource_SearchItem_ShouldDecodeProjectedExpense")
    func sharedItem() throws {
        let json = """
            {"key":"shared:x1","source":"shared","match":null,"entry":{"id":"x1","householdId":"h","title":"Dinner",
             "date":"2026-03-01","totalCents":1200,"shareCents":600,"payerUserId":"u",
             "category":{"name":"Food","icon":"cafe-outline","color":"#E47850"},"note":""}}
            """
        let item = try JSONDecoder().decode(SearchItem.self, from: Data(json.utf8))
        guard case .shared(let expense) = item.payload else {
            Issue.record("expected a shared payload")
            return
        }
        #expect(expense.shareCents == 600)
        #expect(item.match == nil)
        #expect(expense.payer == nil && expense.paidByYou == nil, "servers before MAZ-275 send no payer")
    }

    @Test("whenTheServerSaysWhoPaid_ProjectedExpense_ShouldDecodeThePayer")
    func projectedPayer() throws {
        let json = """
            {"id":"x1","householdId":"h","title":"Dinner","date":"2026-03-01","totalCents":1200,"shareCents":600,
             "payerUserId":"u","payer":{"email":"bea@example.test","displayName":"Béa","deleted":true},
             "paidByYou":false,"category":{"name":"Food","icon":"cafe-outline","color":"#E47850"},"note":""}
            """
        let expense = try JSONDecoder().decode(WireProjectedExpense.self, from: Data(json.utf8))
        #expect(expense.payer == WireExpensePayer(email: "bea@example.test", displayName: "Béa", deleted: true))
        #expect(expense.paidByYou == false)
        #expect(expense.payer?.shownName == "Former member", "a deleted account never shows its email")
    }

    @Test(
        "whenKeyDoesNotMatchSource_SearchItem_ShouldFailToDecode",
        arguments: [
            #"{"key":"shared:a","source":"personal","match":null,"entry":{}}"#,
            #"{"key":"personal:","source":"personal","match":null,"entry":{}}"#,
            #"{"key":"personal:a","source":"all","match":null,"entry":{}}"#,
            #"{"key":"personal:a","source":"personal","match":"fuzzy","entry":{}}"#,
        ])
    func badSearchItem(json: String) {
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SearchItem.self, from: Data(json.utf8)) }
    }

    @Test("whenOptionalsAreNil_SearchRequest_ShouldOmitThemFromJSON")
    func requestOmitsNil() throws {
        let request = SearchRequest(query: "coffee", sort: .amountAscending, pageSize: 10)
        let object = try APIFixtures.object(JSONEncoder().encode(request))
        #expect(Set(object.keys) == ["query", "sort", "pageSize"])
        #expect(object["sort"] as? String == "amount-asc")
    }

    @Test("whenSharedRequestFixtures_SearchRequest_ShouldDecodeAndPassClientValidation")
    func requestFixtures() async throws {
        let transport = StubTransport(
            json: #"{"version":1,"items":[],"totalCount":0,"nextCursor":null}"#)
        let client = try APIFixtures.client(transport: transport)
        for data in try APIFixtures.elements("search-cases.json", "requests") {
            let request = try JSONDecoder().decode(SearchRequest.self, from: data)
            _ = try await client.search(request)
        }
    }

    @Test("whenEntriesHaveOrLackParticipants_WireLedger_ShouldRoundTripAndOmitNil")
    func participantsRoundTrip() throws {
        let categories = [LedgerCategory(id: "c", name: "Food", icon: "i", color: "#E47850", kind: .expense)]
        let split = LedgerEntry(
            id: "s", title: "Dinner", kind: .expense, total: 1000, share: 500, participants: 2, categoryId: "c",
            date: CalendarDate(year: 2026, month: 10, day: 1)!)
        var whole = split
        whole.id = "w"
        whole.share = 1000
        whole.participants = nil
        let rule = RecurringRule(
            id: "r", title: "Rent", kind: .expense, total: 9000, share: 3000, participants: 3, categoryId: "c",
            date: CalendarDate(year: 2026, month: 10, day: 1)!, frequency: .monthly,
            nextDate: CalendarDate(year: 2026, month: 11, day: 1)!, anchorDay: 1)
        let ledger = PennyDomain.Ledger(categories: categories, transactions: [split, whole], recurring: [rule])
        let data = try JSONEncoder().encode(WireLedger(ledger))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let entries = try #require(json["transactions"] as? [[String: Any]])
        #expect(entries[0]["participants"] as? Int == 2)
        #expect(!entries[1].keys.contains("participants"))
        #expect((json["recurring"] as? [[String: Any]])?.first?["participants"] as? Int == 3)
        let again = try PennyDomain.Ledger(wire: JSONDecoder().decode(WireLedger.self, from: data))
        #expect(again == ledger)
    }

    @Test("whenDismissedSuggestionsAreAbsentEmptyOrSet_WireLedger_ShouldRoundTripEachAsItWas")
    func dismissedSuggestionsRoundTrip() throws {
        for dismissed in [nil, [], ["expense|netflix|monthly|1699", "income|tutoring|weekly|6000"]] as [[String]?] {
            let ledger = PennyDomain.Ledger(dismissedSuggestions: dismissed)
            let data = try JSONEncoder().encode(WireLedger(ledger))
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(json["dismissedSuggestions"] as? [String] == dismissed)
            #expect(json.keys.contains("dismissedSuggestions") == (dismissed != nil))
            let again = try PennyDomain.Ledger(wire: JSONDecoder().decode(WireLedger.self, from: data))
            #expect(again == ledger)
        }
    }

    @Test("whenARuleIsInAnotherCurrency_WireLedger_ShouldRoundTripItsAmountCurrencyAndRate")
    func foreignRuleRoundTrip() throws {
        // Contract 2.8.0: the three fields go on the wire; a home rule omits them.
        let music = RecurringRule(
            id: "music", title: "Music", kind: .expense, total: 1510, share: 1510, categoryId: "fun",
            date: CalendarDate(year: 2026, month: 9, day: 24)!, frequency: .monthly,
            nextDate: CalendarDate(year: 2026, month: 10, day: 24)!, anchorDay: 24, originalAmount: 1099,
            originalCurrency: "USD", rate: "1.3742")
        var rent = music
        rent.id = "rent"
        rent.originalAmount = nil
        rent.originalCurrency = nil
        rent.rate = nil
        let ledger = PennyDomain.Ledger(recurring: [music, rent])
        let data = try JSONEncoder().encode(WireLedger(ledger))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rules = try #require(json["recurring"] as? [[String: Any]])
        #expect(rules[0]["originalAmount"] as? Int == 1099)
        #expect(rules[0]["originalCurrency"] as? String == "USD")
        #expect(rules[0]["rate"] as? String == "1.3742")
        #expect(!rules[0].keys.contains("rateStatus") && !rules[0].keys.contains("rateDate"))
        for key in ["originalAmount", "originalCurrency", "rate"] { #expect(!rules[1].keys.contains(key)) }
        let again = try PennyDomain.Ledger(wire: JSONDecoder().decode(WireLedger.self, from: data))
        #expect(again == ledger)
        #expect(again.violations.isEmpty)
    }

    @Test("whenGoldenCurrencyLedgerHasARule_DomainLedger_ShouldDecodeItsForeignFields")
    func foreignRuleFixture() throws {
        let fixture = try Fixtures.decode(CurrencyFixture.self, from: "currency.json")
        let name = "recurring rule in another currency, split equally"
        let item = try #require(fixture.ledgers.first { $0.name == name })
        let wire = try JSONDecoder().decode(WireLedger.self, from: JSONEncoder().encode(item.ledger))
        let rule = try #require(try PennyDomain.Ledger(wire: wire).recurring.first)
        #expect(rule.originalAmount == 1099 && rule.originalCurrency == "USD" && rule.rate == "1.3742")
        #expect(rule.participants == 2 && rule.share == 755)
    }
}
