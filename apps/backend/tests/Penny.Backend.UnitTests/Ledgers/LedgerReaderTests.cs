using System.Text.Json;
using System.Text.Json.Nodes;
using Penny.Backend.Domain.Ledgers;
using Shouldly;
using Xunit;

namespace Penny.Backend.UnitTests.Ledgers;

// The v4 ledger write rules: accepted shapes, every rejected mutation and the
// JavaScript number, whitespace and date semantics shared with the clients.
public sealed class LedgerReaderTests
{
    private const string Valid = """
        {
          "revision": 0,
          "ledger": {
            "version": 4,
            "currency": "CAD",
            "accounts": [{ "id": "visa", "name": "Visa", "type": "credit" }],
            "trips": [{ "id": "montreal", "name": "Montréal", "startDate": "2026-09-10", "endDate": "2026-09-14" }],
            "categories": [
              { "id": "food", "name": "Food", "icon": "cafe-outline", "color": "#E47850", "kind": "expense" },
              { "id": "salary", "name": "Salary", "icon": "briefcase-outline", "color": "#6C9C79", "kind": "income" },
              { "id": "investments", "name": "Investments", "icon": "trending-up-outline", "color": "#678DB1", "kind": "investment" }
            ],
            "transactions": [{
              "id": "dinner", "title": "Dinner", "kind": "expense", "total": 12000, "share": 6000,
              "categoryId": "food", "accountId": "visa", "tripId": "montreal", "date": "2026-09-11", "note": "",
              "receipt": { "id": "receipt-1", "name": "Dinner.pdf", "mime": "application/pdf", "uri": "/api/receipts/receipt-1" }
            }],
            "recurring": [{
              "id": "rent", "title": "Rent", "kind": "expense", "total": 145000, "share": 145000,
              "categoryId": "food", "accountId": "visa", "date": "2026-01-01", "note": "",
              "frequency": "monthly", "nextDate": "2026-02-01", "anchorDay": 1, "active": true
            }]
          }
        }
        """;

    [Fact]
    public void whenValidLedgerRead_Read_ShouldKeepEveryFieldAndOptionalAbsence()
    {
        var write = Read(JsonNode.Parse(Valid)!)!;
        write.Revision.ShouldBe(0);
        var entry = write.Ledger.Transactions.Single();
        entry.Total.ShouldBe(12000);
        entry.Share.ShouldBe(6000);
        entry.Date.ShouldBe(new DateOnly(2026, 9, 11));
        entry.Receipt!.Id.ShouldBe("receipt-1");
        entry.RecurringId.ShouldBeNull();
        write.Ledger.Trips.Single().SharedHouseholdId.ShouldBeNull();
        write.Ledger.Trips.Single().Currency.ShouldBeNull();
        write.Ledger.Recurring.Single().Active.ShouldBeTrue();
    }

    [Theory]
    [InlineData("transaction-account-missing")]
    [InlineData("recurring-account-missing")]
    [InlineData("duplicate-accounts")]
    [InlineData("unknown-account-type")]
    [InlineData("without-accounts")]
    [InlineData("null-accounts")]
    [InlineData("without-trips")]
    [InlineData("trip-ends-before-start")]
    [InlineData("trip-missing")]
    [InlineData("income-on-trip")]
    [InlineData("recurring-on-trip")]
    [InlineData("share-above-total")]
    [InlineData("investment-split")]
    [InlineData("category-kind-mismatch")]
    [InlineData("category-missing")]
    [InlineData("unknown-kind")]
    [InlineData("negative-total")]
    [InlineData("zero-total")]
    [InlineData("fractional-total")]
    [InlineData("string-total")]
    [InlineData("total-above-max")]
    [InlineData("impossible-date")]
    [InlineData("date-before-2000")]
    [InlineData("date-after-2100")]
    [InlineData("short-date")]
    [InlineData("fullwidth-date")]
    [InlineData("null-account-id")]
    [InlineData("null-note")]
    [InlineData("version-1")]
    [InlineData("version-3")]
    [InlineData("version-5")]
    [InlineData("string-version")]
    [InlineData("unknown-currency")]
    [InlineData("negative-revision")]
    [InlineData("fractional-revision")]
    [InlineData("string-revision")]
    [InlineData("last-safe-revision")]
    [InlineData("unsafe-revision")]
    [InlineData("array-body")]
    [InlineData("null-ledger")]
    [InlineData("invalid-color")]
    [InlineData("color-with-newline")]
    [InlineData("empty-category-name")]
    [InlineData("long-title")]
    [InlineData("long-note")]
    [InlineData("blank-account-name")]
    [InlineData("nul-title")]
    [InlineData("lone-surrogate-note")]
    [InlineData("duplicate-transactions")]
    [InlineData("duplicate-categories")]
    [InlineData("anchor-day-zero")]
    [InlineData("anchor-day-32")]
    [InlineData("string-active")]
    [InlineData("daily-frequency")]
    [InlineData("receipt-without-uri")]
    [InlineData("long-receipt-name")]
    [InlineData("long-id")]
    [InlineData("missing-recurring")]
    [InlineData("null-participants")]
    [InlineData("null-recurring-participants")]
    [InlineData("one-participant")]
    [InlineData("participants-above-100")]
    [InlineData("fractional-participants")]
    [InlineData("string-participants")]
    [InlineData("income-participants")]
    [InlineData("investment-recurring-participants")]
    [InlineData("null-dismissed-suggestions")]
    [InlineData("object-dismissed-suggestions")]
    [InlineData("empty-dismissed-suggestion")]
    [InlineData("long-dismissed-suggestion")]
    [InlineData("numeric-dismissed-suggestion")]
    [InlineData("null-dismissed-suggestion")]
    [InlineData("duplicate-dismissed-suggestions")]
    [InlineData("too-many-dismissed-suggestions")]
    [InlineData("nul-dismissed-suggestion")]
    [InlineData("foreign-null-amount")]
    [InlineData("foreign-without-rate")]
    [InlineData("foreign-rate-date-alone")]
    [InlineData("foreign-home-currency")]
    [InlineData("foreign-lowercase-currency")]
    [InlineData("foreign-unknown-currency")]
    [InlineData("foreign-total-mismatch")]
    [InlineData("foreign-edited-with-date")]
    [InlineData("foreign-published-without-date")]
    [InlineData("foreign-noncanonical-rate")]
    [InlineData("foreign-zero-rate")]
    [InlineData("foreign-fractional-amount")]
    [InlineData("foreign-string-amount")]
    [InlineData("foreign-zero-amount")]
    [InlineData("foreign-unknown-status")]
    [InlineData("foreign-huge-conversion")]
    [InlineData("foreign-on-recurring")]
    [InlineData("null-rate-date-on-recurring")]
    [InlineData("rule-foreign-rate-status")]
    [InlineData("rule-foreign-rate-date")]
    [InlineData("rule-foreign-null-rate-status")]
    [InlineData("rule-foreign-without-rate")]
    [InlineData("rule-foreign-without-amount")]
    [InlineData("rule-foreign-without-currency")]
    [InlineData("rule-foreign-null-amount")]
    [InlineData("rule-foreign-home-currency")]
    [InlineData("rule-foreign-unknown-currency")]
    [InlineData("rule-foreign-total-mismatch")]
    [InlineData("rule-foreign-noncanonical-rate")]
    [InlineData("rule-foreign-zero-amount")]
    [InlineData("rule-foreign-amount-above-max")]
    [InlineData("rule-foreign-share-above-total")]
    public void whenLedgerBreaksRule_Read_ShouldReject(string mutation)
    {
        Read(Mutate(mutation)).ShouldBeNull(mutation);
    }

    [Fact]
    public void whenNamesHaveJavaScriptWhitespace_Read_ShouldTrimLikeJavaScript()
    {
        var body = JsonNode.Parse(Valid)!;
        body["ledger"]!["accounts"]![0]!["name"] = (char)0xFEFF + " Visa " + (char)0x2028;
        body["ledger"]!["trips"]![0]!["name"] = (char)0x3000 + "Trip" + (char)0x0085;
        body["ledger"]!["transactions"]![0]!["title"] = " Dinner ";
        var write = Read(body)!;
        write.Ledger.Accounts.Single().Name.ShouldBe("Visa");
        // U+0085 is not JavaScript whitespace, so it stays.
        write.Ledger.Trips.Single().Name.ShouldBe("Trip" + (char)0x0085);
        // Titles are never trimmed.
        write.Ledger.Transactions.Single().Title.ShouldBe(" Dinner ");
    }

    [Theory]
    [InlineData("1200.0", 1200L)]
    [InlineData("1.2e3", 1200L)]
    [InlineData("99999999999", 99999999999L)]
    public void whenAmountUsesJavaScriptNumberForm_Read_ShouldAcceptExactCents(
        string raw,
        long cents
    )
    {
        var text = Valid.Replace(
            "\"total\": 145000, \"share\": 145000",
            $"\"total\": {raw}, \"share\": {raw}",
            StringComparison.Ordinal
        );
        Read(JsonNode.Parse(text)!)!.Ledger.Recurring.Single().Total.ShouldBe(cents);
    }

    [Fact]
    public void whenParticipantsSent_Read_ShouldKeepThemOnExpensesOnly()
    {
        var body = JsonNode.Parse(Valid)!;
        body["ledger"]!["transactions"]![0]!["participants"] = 3.0;
        body["ledger"]!["recurring"]![0]!["participants"] = 100;
        var write = Read(body)!;
        write.Ledger.Transactions.Single().Participants.ShouldBe(3);
        write.Ledger.Recurring.Single().Participants.ShouldBe(100);
        var absent = Read(JsonNode.Parse(Valid)!)!;
        absent.Ledger.Transactions.Single().Participants.ShouldBeNull();
        absent.Ledger.Recurring.Single().Participants.ShouldBeNull();
    }

    [Fact]
    public void whenForeignAmountSent_Read_ShouldKeepItExactly()
    {
        var body = JsonNode.Parse(Valid)!;
        var entry = body["ledger"]!["transactions"]![0]!.AsObject();
        Foreign(entry);
        Read(body)!
            .Ledger.Transactions.Single()
            .Foreign.ShouldBe(
                new ForeignAmount(10000, "USD", "1.2", "published", new(2026, 9, 11))
            );
        entry["rateStatus"] = "edited";
        entry["rate"] = "1.19999999";
        entry.Remove("rateDate");
        // 10000 cents x 1.19999999 = 11999.9999 cents, rounded half up once.
        Read(body)!
            .Ledger.Transactions.Single()
            .Foreign.ShouldBe(new ForeignAmount(10000, "USD", "1.19999999", "edited", null));
        Read(JsonNode.Parse(Valid)!)!.Ledger.Transactions.Single().Foreign.ShouldBeNull();
    }

    [Fact]
    public void whenRuleInAnotherCurrencySent_Read_ShouldKeepItExactly()
    {
        var body = JsonNode.Parse(Valid)!;
        var rule = body["ledger"]!["recurring"]![0]!.AsObject();
        RuleForeign(rule);
        Read(body)!
            .Ledger.Recurring.Single()
            .Foreign.ShouldBe(new RuleForeignAmount(100000, "USD", "1.45"));
        // An equal split of the converted total, like any rule.
        rule["participants"] = 2;
        rule["share"] = 72500;
        Read(body)!.Ledger.Recurring.Single().Share.ShouldBe(72500);
        Read(JsonNode.Parse(Valid)!)!.Ledger.Recurring.Single().Foreign.ShouldBeNull();
    }

    [Fact]
    public void whenRevisionIsHuge_Read_ShouldAcceptItExactly()
    {
        var body = JsonNode.Parse(Valid)!;
        body["revision"] = 9_007_199_254_740_990;
        Read(body)!.Revision.ShouldBe(9_007_199_254_740_990);
    }

    [Fact]
    public void whenKeysRepeatOrAreUnknown_Read_ShouldUseLastValueAndIgnoreUnknown()
    {
        var text = Valid.Replace(
            "\"currency\": \"CAD\"",
            "\"currency\": \"JPY\", \"currency\": \"USD\", \"extra\": null",
            StringComparison.Ordinal
        );
        Read(JsonNode.Parse(text)!)!.Ledger.Currency.ShouldBe("USD");
    }

    [Theory]
    [InlineData("2024-02-29", true)]
    [InlineData("2026-02-30", false)]
    [InlineData("not-a-date", false)]
    [InlineData("2000-01-01", true)]
    [InlineData("2100-12-31", true)]
    [InlineData("1999-12-31", false)]
    [InlineData("2026-01-01 ", false)]
    public void whenCalendarDateChecked_TryParse_ShouldAcceptOnlyRealDaysFrom2000To2100(
        string value,
        bool valid
    )
    {
        LedgerDates.TryParse(value, out _).ShouldBe(valid);
    }

    [Fact]
    public void whenDismissedSuggestionsSent_Read_ShouldKeepThemVerbatimAndInOrder()
    {
        var body = JsonNode.Parse(Valid)!;
        // Opaque to the server: any 1-200 character strings, the newest last, case kept.
        body["ledger"]!["dismissedSuggestions"] = new JsonArray(
            "expense|netflix|monthly|1699",
            "income|salary|weekly|120000",
            "Expense|netflix|monthly|1699",
            "x",
            new string('z', 200)
        );
        Read(body)!
            .Ledger.DismissedSuggestions.ShouldBe([
                "expense|netflix|monthly|1699",
                "income|salary|weekly|120000",
                "Expense|netflix|monthly|1699",
                "x",
                new string('z', 200),
            ]);
    }

    [Fact]
    public void whenDismissedSuggestionsAbsentEmptyOrFull_Read_ShouldAcceptThem()
    {
        Read(JsonNode.Parse(Valid)!)!.Ledger.DismissedSuggestions.ShouldBeEmpty();
        var empty = JsonNode.Parse(Valid)!;
        empty["ledger"]!["dismissedSuggestions"] = new JsonArray();
        Read(empty)!.Ledger.DismissedSuggestions.ShouldBeEmpty();
        var full = JsonNode.Parse(Valid)!;
        full["ledger"]!["dismissedSuggestions"] = Dismissals(LedgerLimits.MaxDismissedSuggestions);
        Read(full)!.Ledger.DismissedSuggestions.Count.ShouldBe(500);
    }

    private static JsonArray Dismissals(int count) =>
        new([
            .. Enumerable
                .Range(0, count)
                .Select(index => (JsonNode?)JsonValue.Create($"expense|item {index}|monthly|100")),
        ]);

    private static LedgerWrite? Read(JsonNode body) => Read(body.ToJsonString());

    private static LedgerWrite? Read(string json)
    {
        using var document = JsonDocument.Parse(json);
        return LedgerReader.Read(document.RootElement);
    }

    // The valid entry's total ($120.00) paid as US$100.00 at 1.2 (contract 2.4.0).
    private static void Foreign(JsonObject entry)
    {
        entry["originalAmount"] = 10000;
        entry["originalCurrency"] = "USD";
        entry["rate"] = "1.2";
        entry["rateStatus"] = "published";
        entry["rateDate"] = "2026-09-11";
    }

    // The valid rule's total ($1,450.00) as US$1,000.00 at 1.45 (contract 2.8.0): no rate
    // status or date.
    private static void RuleForeign(JsonObject rule)
    {
        rule["originalAmount"] = 100000;
        rule["originalCurrency"] = "USD";
        rule["rate"] = "1.45";
    }

    private static string Mutate(string mutation)
    {
        var body = JsonNode.Parse(Valid)!;
        var ledger = body["ledger"]!.AsObject();
        var entry = ledger["transactions"]![0]!.AsObject();
        var rule = ledger["recurring"]![0]!.AsObject();
        switch (mutation)
        {
            case "transaction-account-missing":
                entry["accountId"] = "missing";
                break;
            case "recurring-account-missing":
                rule["accountId"] = "missing";
                break;
            case "duplicate-accounts":
                ledger["accounts"]!.AsArray().Add(ledger["accounts"]![0]!.DeepClone());
                break;
            case "unknown-account-type":
                ledger["accounts"]![0]!["type"] = "unknown";
                break;
            case "without-accounts":
                ledger.Remove("accounts");
                break;
            case "null-accounts":
                ledger["accounts"] = null;
                break;
            case "without-trips":
                ledger.Remove("trips");
                entry.Remove("tripId");
                break;
            case "trip-ends-before-start":
                ledger["trips"]![0]!["endDate"] = "2026-09-01";
                break;
            case "trip-missing":
                entry["tripId"] = "missing";
                break;
            case "income-on-trip":
                entry["kind"] = "income";
                entry["categoryId"] = "salary";
                entry["share"] = 12000;
                break;
            case "recurring-on-trip":
                rule["tripId"] = "montreal";
                break;
            case "share-above-total":
                entry["share"] = 999999;
                break;
            case "investment-split":
                rule["kind"] = "investment";
                rule["categoryId"] = "investments";
                rule["share"] = 50000;
                break;
            case "category-kind-mismatch":
                rule["kind"] = "income";
                break;
            case "category-missing":
                entry["categoryId"] = "missing";
                break;
            case "unknown-kind":
                entry["kind"] = "unknown";
                break;
            case "negative-total":
                entry["total"] = -1;
                break;
            case "zero-total":
                entry["total"] = 0;
                entry["share"] = 0;
                break;
            case "fractional-total":
                entry["total"] = 12000.5;
                break;
            case "string-total":
                entry["total"] = "12000";
                break;
            case "total-above-max":
                entry["total"] = 100_000_000_000;
                break;
            case "impossible-date":
                entry["date"] = "2026-02-30";
                break;
            case "date-before-2000":
                entry["date"] = "1999-12-31";
                break;
            case "date-after-2100":
                rule["nextDate"] = "2101-01-01";
                break;
            case "short-date":
                entry["date"] = "2026-9-11";
                break;
            case "fullwidth-date":
                entry["date"] = new string((char)0xFF12, 1) + "026-09-11";
                break;
            case "null-account-id":
                entry["accountId"] = null;
                break;
            case "null-note":
                entry["note"] = null;
                break;
            case "version-1":
                ledger["version"] = 1;
                break;
            case "version-3":
                ledger["version"] = 3;
                break;
            case "version-5":
                ledger["version"] = 5;
                break;
            case "string-version":
                ledger["version"] = "4";
                break;
            case "unknown-currency":
                ledger["currency"] = "XXX";
                break;
            case "negative-revision":
                body["revision"] = -1;
                break;
            case "fractional-revision":
                body["revision"] = 0.5;
                break;
            case "string-revision":
                body["revision"] = "0";
                break;
            case "last-safe-revision":
                body["revision"] = LedgerLimits.MaxSafeInteger;
                break;
            case "unsafe-revision":
                body["revision"] = 9_007_199_254_740_993d;
                break;
            case "array-body":
                return new JsonArray(body.DeepClone()).ToJsonString();
            case "null-ledger":
                body["ledger"] = null;
                break;
            case "invalid-color":
                ledger["categories"]![0]!["color"] = "#E4785G";
                break;
            case "color-with-newline":
                ledger["categories"]![0]!["color"] = "#E47850\n";
                break;
            case "empty-category-name":
                ledger["categories"]![0]!["name"] = "";
                break;
            case "long-title":
                entry["title"] = new string('t', 101);
                break;
            case "long-note":
                entry["note"] = new string('n', 1001);
                break;
            case "blank-account-name":
                ledger["accounts"]![0]!["name"] = " \t ";
                break;
            case "nul-title":
                entry["title"] = "Din" + (char)0 + "ner";
                break;
            case "lone-surrogate-note":
                // Raw JSON: JsonNode cannot hold an unpaired surrogate.
                return Valid.Replace(
                    "\"date\": \"2026-09-11\", \"note\": \"\"",
                    "\"date\": \"2026-09-11\", \"note\": \"" + (char)92 + "ud800\"",
                    StringComparison.Ordinal
                );
            case "duplicate-transactions":
                ledger["transactions"]!.AsArray().Add(entry.DeepClone());
                break;
            case "duplicate-categories":
                ledger["categories"]!.AsArray().Add(ledger["categories"]![0]!.DeepClone());
                break;
            case "anchor-day-zero":
                rule["anchorDay"] = 0;
                break;
            case "anchor-day-32":
                rule["anchorDay"] = 32;
                break;
            case "string-active":
                rule["active"] = "true";
                break;
            case "daily-frequency":
                rule["frequency"] = "daily";
                break;
            case "receipt-without-uri":
                entry["receipt"]!.AsObject().Remove("uri");
                break;
            case "long-receipt-name":
                entry["receipt"]!["name"] = new string('r', 256);
                break;
            case "long-id":
                entry["id"] = new string('i', 101);
                break;
            case "missing-recurring":
                ledger.Remove("recurring");
                break;
            case "null-participants":
                entry["participants"] = null;
                break;
            case "null-recurring-participants":
                rule["participants"] = null;
                break;
            case "one-participant":
                entry["participants"] = 1;
                break;
            case "participants-above-100":
                rule["participants"] = 101;
                break;
            case "fractional-participants":
                entry["participants"] = 2.5;
                break;
            case "string-participants":
                entry["participants"] = "3";
                break;
            case "income-participants":
                entry["kind"] = "income";
                entry["categoryId"] = "salary";
                entry["share"] = 12000;
                entry.Remove("tripId");
                entry["participants"] = 2;
                break;
            case "investment-recurring-participants":
                rule["kind"] = "investment";
                rule["categoryId"] = "investments";
                rule["participants"] = 2;
                break;
            case "null-dismissed-suggestions":
                ledger["dismissedSuggestions"] = null;
                break;
            case "object-dismissed-suggestions":
                ledger["dismissedSuggestions"] = new JsonObject();
                break;
            case "empty-dismissed-suggestion":
                ledger["dismissedSuggestions"] = new JsonArray("expense|rent|monthly|145000", "");
                break;
            case "long-dismissed-suggestion":
                ledger["dismissedSuggestions"] = new JsonArray(new string('a', 201));
                break;
            case "numeric-dismissed-suggestion":
                ledger["dismissedSuggestions"] = new JsonArray(1699);
                break;
            case "null-dismissed-suggestion":
                ledger["dismissedSuggestions"] = new JsonArray((JsonNode?)null);
                break;
            case "duplicate-dismissed-suggestions":
                ledger["dismissedSuggestions"] = new JsonArray(
                    "expense|netflix|monthly|1699",
                    "expense|rent|monthly|145000",
                    "expense|netflix|monthly|1699"
                );
                break;
            case "too-many-dismissed-suggestions":
                ledger["dismissedSuggestions"] = Dismissals(501);
                break;
            case "nul-dismissed-suggestion":
                ledger["dismissedSuggestions"] = new JsonArray("expense|a\u0000|monthly|1");
                break;
            case "foreign-null-amount":
                Foreign(entry);
                entry["originalAmount"] = null;
                break;
            case "foreign-without-rate":
                Foreign(entry);
                entry.Remove("rate");
                break;
            case "foreign-rate-date-alone":
                entry["rateDate"] = "2026-09-11";
                break;
            case "foreign-home-currency":
                Foreign(entry);
                entry["originalAmount"] = 12000;
                entry["originalCurrency"] = "CAD";
                entry["rate"] = "1";
                break;
            case "foreign-lowercase-currency":
                Foreign(entry);
                entry["originalCurrency"] = "usd";
                break;
            case "foreign-unknown-currency":
                Foreign(entry);
                entry["originalCurrency"] = "XXX";
                break;
            case "foreign-total-mismatch":
                Foreign(entry);
                entry["total"] = 12001;
                break;
            case "foreign-edited-with-date":
                Foreign(entry);
                entry["rateStatus"] = "edited";
                break;
            case "foreign-published-without-date":
                Foreign(entry);
                entry.Remove("rateDate");
                break;
            case "foreign-noncanonical-rate":
                Foreign(entry);
                entry["rate"] = "1.20";
                break;
            case "foreign-zero-rate":
                Foreign(entry);
                entry["rate"] = "0";
                break;
            case "foreign-fractional-amount":
                Foreign(entry);
                entry["originalAmount"] = 10000.5;
                break;
            case "foreign-string-amount":
                Foreign(entry);
                entry["originalAmount"] = "10000";
                break;
            case "foreign-zero-amount":
                Foreign(entry);
                entry["originalAmount"] = 0;
                break;
            case "foreign-unknown-status":
                Foreign(entry);
                entry["rateStatus"] = "manual";
                break;
            case "foreign-huge-conversion":
                Foreign(entry);
                entry["originalAmount"] = 99_999_999_999;
                entry["rate"] = "999999999.99999999";
                break;
            case "foreign-on-recurring":
                Foreign(rule);
                rule["total"] = 12000;
                rule["share"] = 12000;
                break;
            case "null-rate-date-on-recurring":
                rule["rateDate"] = null;
                break;
            case "rule-foreign-rate-status":
                RuleForeign(rule);
                rule["rateStatus"] = "provisional";
                break;
            case "rule-foreign-rate-date":
                RuleForeign(rule);
                rule["rateDate"] = "2026-01-01";
                break;
            case "rule-foreign-null-rate-status":
                RuleForeign(rule);
                rule["rateStatus"] = null;
                break;
            case "rule-foreign-without-rate":
                RuleForeign(rule);
                rule.Remove("rate");
                break;
            case "rule-foreign-without-amount":
                RuleForeign(rule);
                rule.Remove("originalAmount");
                break;
            case "rule-foreign-without-currency":
                RuleForeign(rule);
                rule.Remove("originalCurrency");
                break;
            case "rule-foreign-null-amount":
                RuleForeign(rule);
                rule["originalAmount"] = null;
                break;
            case "rule-foreign-home-currency":
                RuleForeign(rule);
                rule["originalCurrency"] = "CAD";
                rule["rate"] = "1";
                rule["total"] = 100000;
                rule["share"] = 100000;
                break;
            case "rule-foreign-unknown-currency":
                RuleForeign(rule);
                rule["originalCurrency"] = "XYZ";
                break;
            case "rule-foreign-total-mismatch":
                RuleForeign(rule);
                rule["total"] = 145001;
                break;
            case "rule-foreign-noncanonical-rate":
                RuleForeign(rule);
                rule["rate"] = "1.4500";
                break;
            case "rule-foreign-zero-amount":
                RuleForeign(rule);
                rule["originalAmount"] = 0;
                break;
            case "rule-foreign-amount-above-max":
                RuleForeign(rule);
                rule["originalAmount"] = 100_000_000_000;
                break;
            case "rule-foreign-share-above-total":
                RuleForeign(rule);
                rule["share"] = 145001;
                break;
            default:
                throw new ArgumentOutOfRangeException(nameof(mutation));
        }
        return body.ToJsonString();
    }
}
