import CoreGraphics
import Foundation
import PDFKit
import PennyData
import PennyDesign
import PennyDomain
import SwiftUI
import Testing

@testable import PennyUI

/// The household and trip receipt (MAZ-296): what it prints, and its image, PDF and print pages,
/// drawn on the CPU as the sheet does. With `PENNY_RECEIPT_RENDER_DIR` set, the images are saved
/// there for review (the "snapshots": a trip, a household month, a long receipt, an empty month and
/// the Subtotals page).
@MainActor
@Suite("Printed receipt")
struct PrintedReceiptTests {
    static let locale = Locale(identifier: "en_CA")
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Toronto") ?? .gmt
        calendar.locale = locale
        return calendar
    }
    /// Sun Nov 29, 2026, 9:41 PM in Toronto.
    static let printed = Date(timeIntervalSince1970: 1_796_006_460)

    static let apartment = WireHousehold(
        id: "h-apt", name: "Apartment", currency: "CAD", creatorId: "u-max", createdAt: 1_772_323_200_000,
        memberCount: 3)
    static let lisbon = WireHousehold(
        id: "h-lis", name: "Lisbon", currency: "CAD", creatorId: "u-max", createdAt: 1_772_323_200_000, memberCount: 4,
        trip: WireHouseholdTrip(startDate: "2026-11-12", endDate: "2026-11-19"))
    static let flat = [
        HouseholdReceipt.Member(userId: "u-max", name: "Max"), HouseholdReceipt.Member(userId: "u-mira", name: "Mira"),
        HouseholdReceipt.Member(userId: "u-jo", name: "Jo"),
    ]
    static let travellers = [
        HouseholdReceipt.Member(userId: "u-max", name: "Max"), HouseholdReceipt.Member(userId: "u-sam", name: "Sam"),
        HouseholdReceipt.Member(userId: "u-mira", name: "Mira"), HouseholdReceipt.Member(userId: "u-jo", name: "Jo"),
    ]

    static func expense(
        _ id: String, _ date: String, _ title: String, _ total: Int64, _ payer: String, _ category: String,
        among ids: [String], original: (Int64, String)? = nil
    ) throws -> HouseholdReceipt.Expense {
        HouseholdReceipt.Expense(
            id: id, date: date, title: title, totalCents: total, payerUserId: payer,
            splits: try HouseholdSplit.equal(total: total, memberIds: ids), category: category,
            originalAmount: original?.0, originalCurrency: original?.1, rate: original == nil ? nil : "1.53")
    }

    static func month(_ key: String, lines: Int? = nil) throws -> PrintedReceiptContent {
        let ids = flat.map(\.userId)
        var expenses: [HouseholdReceipt.Expense] = [
            HouseholdReceipt.Expense(
                id: "rent", date: "2026-11-01", title: "Rent", totalCents: 290_000, payerUserId: "u-max",
                splits: try HouseholdSplit.percent(
                    total: 290_000, basisPoints: ["u-max": 5000, "u-mira": 2500, "u-jo": 2500]), category: "Home"),
            try expense("net", "2026-11-02", "Internet", 6510, "u-mira", "Home", among: ids),
            try expense("costco", "2026-11-03", "Costco run", 18420, "u-jo", "Groceries", among: ids),
            try expense(
                "amazon", "2026-11-10", "Amazon.com", 4200, "u-jo", "Home", among: ids, original: (2999, "USD")),
            try expense("metro", "2026-11-12", "Metro", 13245, "u-max", "Groceries", among: ids),
        ]
        if let lines {
            for index in 0..<lines {
                let day = 1 + index % 28
                expenses.append(
                    try expense(
                        "extra\(index)", "2026-11-\(day < 10 ? "0" : "")\(day)", "Corner store \(index + 1)",
                        Int64(1000 + index * 37), ["u-max", "u-mira", "u-jo"][index % 3], "Groceries", among: ids))
            }
        }
        let input = HouseholdReceipt.Input(
            currency: "CAD", members: flat, expenses: expenses, reimbursements: [], month: key)
        return PrintedReceiptContent(
            try HouseholdReceipt(input), household: apartment, members: flat, modes: ["rent": "percent"],
            printed: printed, calendar: calendar, locale: locale)
    }

    static func trip() throws -> PrintedReceiptContent {
        let ids = travellers.map(\.userId)
        let input = HouseholdReceipt.Input(
            currency: "CAD", members: travellers,
            expenses: [
                try expense("flights", "2026-10-02", "Flights", 82400, "u-sam", "Transport", among: ids),
                try expense("alfama", "2026-10-08", "Apartment in Alfama", 36800, "u-max", "Stay", among: ids),
                try expense(
                    "pasteis", "2026-11-13", "Pastéis de Belém", 2816, "u-jo", "Food & drinks", among: ids,
                    original: (1840, "EUR")),
                try expense(
                    "fado", "2026-11-17", "Fado night", 14688, "u-jo", "Fun", among: ids, original: (9600, "EUR")),
            ],
            reimbursements: [])
        return PrintedReceiptContent(
            try HouseholdReceipt(input), household: lisbon, members: travellers, modes: [:], printed: printed,
            calendar: calendar, locale: locale)
    }

    @Test("whenAHouseholdMonthIsPrinted_Receipt_ShouldReadAsTheCardDoes")
    func householdText() throws {
        let content = try Self.month("2026-11")
        #expect(content.period == "NOVEMBER 1–30, 2026")
        #expect(content.kind == "Household receipt")
        #expect(content.stampDate == "SUN 29 NOV 2026")
        #expect(content.stampTime.hasPrefix("9:41 P"))
        #expect(content.members == "Max · Mira · Jo")
        #expect(content.code == "APA 2026 11")
        #expect(content.fileName == "apartment-2026-11")
        #expect(content.lines.first?.date == "NOV 01")
        #expect(content.lines.first?.amount == "2,900.00")
        #expect(content.lines.first?.detail == "Max paid · split by percent")
        #expect(content.lines[1].detail == "Mira paid")
        #expect(content.lines.first { $0.title == "Amazon.com" }?.detail == "US$29.99 · Jo paid")
        #expect(content.count == "5 ITEMS")
        #expect(content.settleTitle == "SETTLE UP · NOV 30")
        #expect(content.settle.allSatisfy { $0.name.hasSuffix("pays Max") })
        #expect(!content.members.contains("You"))
        #expect(content.people.first?.net.hasPrefix("+") == true)
        #expect(content.people.last?.net.hasPrefix(MoneyFormat.minus) == true)
    }

    @Test("whenATripIsPrinted_Receipt_ShouldCoverTheWholeTrip")
    func tripText() throws {
        let content = try Self.trip()
        #expect(content.period == "NOV 12–19, 2026 · WHOLE TRIP")
        #expect(content.kind == "Trip receipt")
        #expect(content.settleTitle == "SETTLE UP · WHOLE TRIP")
        #expect(content.fileName == "lisbon")
        // Bookings before the trip are on it, oldest first.
        #expect(content.lines.map(\.date) == ["OCT 02", "OCT 08", "NOV 13", "NOV 17"])
        #expect(content.lines[2].detail == "€18.40 · Jo paid")
        #expect(content.subtotalsNote == "Subtotals in CAD, the trip's currency.")
    }

    @Test("whenAMonthIsEmpty_Receipt_ShouldPrintNothingToSettle")
    func emptyText() throws {
        let content = try Self.month("2026-06")
        #expect(content.isEmpty)
        #expect(content.count == "0 ITEMS")
        #expect(content.total == "$0.00")
        #expect(content.shares.isEmpty && content.settle.isEmpty)
        #expect(content.emptyPeriod == "June 2026")
        #expect(PrintedReceiptRender.slips(content, subtotals: true) == [.receipt])
    }

    @Test("whenNamesAreSlugged_FileName_ShouldBePlainAndLowerCase")
    func slugs() {
        #expect(PrintedReceiptContent.slug("Chez Moi!") == "chez-moi")
        #expect(PrintedReceiptContent.slug("Café Ünter") == "cafe-unter")
        #expect(PrintedReceiptContent.slug("🏠") == "receipt")
        #expect(PrintedReceiptContent.code("Lisbon", year: 2026, month: 11) == "LIS 2026 11")
    }

    /// Each snapshot renders on the CPU at the paper's width (300 points at 3×), its paper drawn
    /// and light, and a longer receipt is taller.
    @Test("whenRendered_ReceiptImages_ShouldBeDrawnAtThePapersWidth")
    func render() throws {
        let directory = ProcessInfo.processInfo.environment["PENNY_RECEIPT_RENDER_DIR"].map { URL(filePath: $0) }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        let cases: [(String, PrintedReceiptContent, PrintedReceiptPaper.Slip)] = [
            ("receipt-trip", try Self.trip(), .receipt),
            ("receipt-household-month", try Self.month("2026-11"), .receipt),
            ("receipt-long", try Self.month("2026-11", lines: 40), .receipt),
            ("receipt-empty", try Self.month("2026-06"), .receipt),
            ("receipt-subtotals", try Self.trip(), .subtotals),
        ]
        var heights: [String: Int] = [:]
        for (name, content, slip) in cases {
            let image = try #require(PrintedReceiptRender.image(content, slip: slip), "\(name)")
            #expect(image.width == 900, "\(name)")
            #expect(PrintedReceiptRender.isDrawn(image), "\(name)")
            let bytes = try YearReviewViewTests.rgba(image)
            // The paper in the middle, beside the text: light in every appearance.
            let (red, green, blue) = YearReviewViewTests.pixel(bytes, width: image.width, x: 20, y: image.height / 2)
            #expect(red > 235 && green > 235 && blue > 225, "\(name) paper \(red),\(green),\(blue)")
            // Upright: the dark Penny mark is near the top, in the middle.
            let mark = (0..<60).map {
                YearReviewViewTests.pixel(bytes, width: image.width, x: image.width / 3 + $0 * 2, y: 90)
            }
            #expect(mark.contains { $0.0 < 80 }, "\(name) mark")
            heights[name] = image.height
            if let directory { try YearReviewViewTests.save(image, to: directory.appending(path: "\(name).png")) }
        }
        #expect((heights["receipt-long"] ?? 0) > (heights["receipt-household-month"] ?? 0) + 40 * 3 * 30)
        #expect((heights["receipt-empty"] ?? 0) < (heights["receipt-household-month"] ?? 0))
    }

    @Test("whenSaved_ReceiptPDF_ShouldHaveAPagePerSlip")
    func pdf() throws {
        let content = try Self.trip()
        let oneData = try #require(PrintedReceiptRender.pdf(content, subtotals: false))
        let one = try #require(PDFDocument(data: oneData))
        #expect(one.pageCount == 1)
        #expect(one.page(at: 0)?.bounds(for: .mediaBox).width == PrintedReceiptPaper.width)
        #expect(one.string?.contains("TOTAL") == true)
        #expect(one.string?.contains("Fado night") == true)
        let twoData = try #require(PrintedReceiptRender.pdf(content, subtotals: true))
        let two = try #require(PDFDocument(data: twoData))
        #expect(two.pageCount == 2)
        #expect(two.page(at: 1)?.string?.contains("BY CATEGORY") == true)
        let emptyData = try #require(PrintedReceiptRender.pdf(try Self.month("2026-06"), subtotals: true))
        let empty = try #require(PDFDocument(data: emptyData))
        #expect(empty.pageCount == 1)
        if let directory = ProcessInfo.processInfo.environment["PENNY_RECEIPT_RENDER_DIR"].map({ URL(filePath: $0) }) {
            try two.dataRepresentation()?.write(to: directory.appending(path: "receipt-trip.pdf"))
        }
    }

    @Test("whenPrinted_LongReceipt_ShouldCarryOnToLetterPages")
    func printPages() throws {
        let long = try Self.month("2026-11", lines: 60)
        let documentData = try #require(PrintedReceiptRender.printPDF(long, subtotals: true))
        let document = try #require(PDFDocument(data: documentData))
        #expect(document.pageCount >= 3)
        #expect(document.page(at: 0)?.bounds(for: .mediaBox).size == CGSize(width: 612, height: 792))
        let shortData = try #require(PrintedReceiptRender.printPDF(try Self.trip(), subtotals: false))
        let short = try #require(PDFDocument(data: shortData))
        #expect(short.pageCount == 1)
    }
}

extension PrintedReceiptTests {
    @Test("whenMembersShareAFirstName_Receipt_ShouldPrintFirstNamesOnlyWhereTheyDiffer")
    func shortNames() {
        let names = PrintedReceiptContent.shortNames([
            .init(userId: "a", name: "Béa Tremblay"), .init(userId: "b", name: "Max Falicoff"),
            .init(userId: "c", name: "Max Roy"), .init(userId: "d", name: "Former member"),
        ])
        #expect(names == ["a": "Béa", "b": "Max Falicoff", "c": "Max Roy", "d": "Former member"])
    }

    @Test("whenAMemberHasNoDisplayName_Receipt_ShouldNeverPrintTheirEmail")
    func noEmail() {
        let member = WireHouseholdMember(
            userId: "c", email: "cam.12ab@example.test", joinedAt: 0, joinedOn: nil, leftAt: 1, displayName: nil)
        #expect(PrintedReceiptContent.printedName(member) == "cam.12ab")
    }
}
