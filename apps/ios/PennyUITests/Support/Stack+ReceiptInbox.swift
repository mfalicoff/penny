import Foundation
import XCTest

/// Emailed receipts (MAZ-184) as the outside world sends them: the account's receipt address
/// through the real API, then a raw email through the run's Email Worker (`wrangler dev`), as
/// Cloudflare Email Routing would hand it over. Needs `PENNY_STACK_EMAIL=1` (`penny-env --email`).
extension Stack {
    /// The run's Email Worker, or a skip (a failure under `ios.sh ui-test` with
    /// `PENNY_STACK_EMAIL=1`, where the worker must be there).
    func emailWorker() throws -> URL {
        if let worker = configuration.emailWorker { return worker }
        throw XCTSkip("No Email Worker: run with PENNY_STACK_EMAIL=1 (penny-env --email).")
    }

    /// Turns on the account's receipt address (`POST /api/receipt-email`) and returns it.
    func createReceiptAddress(token: String) async throws -> String {
        let body = try await send(
            "POST", configuration.apiURL.appending(path: "api/receipt-email"), body: [:], token: token)
        guard let address = (body["address"] as? [String: Any])?["address"] as? String else {
            throw StackError.malformed("POST /api/receipt-email")
        }
        return address
    }

    /// Sends a synthetic receipt email with one PDF attachment to `address` through the Email
    /// Worker. Synthetic content only: never a real person's mail.
    func mailReceipt(to address: String, subject: String, attachment name: String, pdf: Data) async throws {
        var url = URLComponents(
            url: try emailWorker().appending(path: "cdn-cgi/handler/email"), resolvingAgainstBaseURL: false)
        url?.queryItems = [
            URLQueryItem(name: "from", value: "orders@shop.example.test"), URLQueryItem(name: "to", value: address),
        ]
        guard let target = url?.url else { throw StackError.malformed("Email Worker URL") }
        var request = URLRequest(url: target, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.httpBody = Self.receiptEmail(to: address, subject: subject, attachment: name, pdf: pdf)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw StackError.status("Email Worker", status, String(decoding: data, as: UTF8.self))
        }
    }

    /// The inbox's items for `status` (`to_attach` by default).
    func receiptInbox(token: String, status: String = "to_attach") async throws -> [[String: Any]] {
        var url = URLComponents(
            url: configuration.apiURL.appending(path: "api/receipt-inbox"), resolvingAgainstBaseURL: false)
        url?.queryItems = [URLQueryItem(name: "status", value: status)]
        guard let target = url?.url else { throw StackError.malformed("receipt inbox URL") }
        return try await send("GET", target, token: token)["items"] as? [[String: Any]] ?? []
    }

    /// Waits until the inbox (To review) satisfies `done`: delivery and rendering take a few seconds.
    func waitForReceiptInbox(
        token: String, timeout: TimeInterval = 90, until done: ([[String: Any]]) -> Bool
    ) async throws -> [[String: Any]] {
        let deadline = Date.now.addingTimeInterval(timeout)
        while true {
            let items = try await receiptInbox(token: token)
            if done(items) { return items }
            if Date.now > deadline {
                throw UIExpectationFailed(description: "The receipt inbox never reached the expected state: \(items)")
            }
            try await Task.sleep(for: .seconds(1))
        }
    }

    /// A MIME message like `scripts/test-env/email.mjs`'s `receiptEmail`.
    nonisolated static func receiptEmail(to address: String, subject: String, attachment name: String, pdf: Data)
        -> Data
    {
        let boundary = "penny-\(UUID().uuidString.prefix(8))"
        let encoded = pdf.base64EncodedString(options: [
            .lineLength76Characters, .endLineWithCarriageReturn,
            .endLineWithLineFeed,
        ])
        let lines = [
            "From: Acme Store <orders@shop.example.test>",
            "To: \(address)",
            "Subject: \(subject)",
            "Date: \(Self.mailDate.string(from: .now))",
            "Message-ID: <\(UUID().uuidString)@shop.example.test>",
            "MIME-Version: 1.0",
            "Content-Type: multipart/mixed; boundary=\"\(boundary)\"",
            "",
            "--\(boundary)",
            "Content-Type: text/html; charset=utf-8",
            "",
            "<p>Order confirmed. Total <b>$42.00</b></p>",
            "--\(boundary)",
            "Content-Type: application/pdf; name=\"\(name)\"",
            "Content-Disposition: attachment; filename=\"\(name)\"",
            "Content-Transfer-Encoding: base64",
            "",
            encoded,
            "--\(boundary)--",
            "",
        ]
        return Data(lines.joined(separator: "\r\n").utf8)
    }
}

extension Stack {
    /// RFC 5322 dates ("Sat, 05 Dec 2026 12:00:00 +0000").
    nonisolated static var mailDate: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        return formatter
    }
}
