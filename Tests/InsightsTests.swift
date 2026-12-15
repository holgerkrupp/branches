import CryptoKit
import XCTest
@testable import ReleaseServices

private final class Recorder: HTTPTransport, @unchecked Sendable {
    var requests: [URLRequest] = []
    let answer: (URLRequest) -> (Data, Int)
    init(_ answer: @escaping (URLRequest) -> (Data, Int)) { self.answer = answer }
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        return answer(request)
    }
}

final class InsightsTests: XCTestCase {
    private let credentials = AppStoreCredentials(issuerID: "i", keyID: "K", privateKey: P256.Signing.PrivateKey().pemRepresentation)

    private static let report = [
        "SKU\tProduct Type Identifier\tUnits\tDeveloper Proceeds\tCustomer Currency\tCountry Code\tCurrency of Proceeds\tApple Identifier\tCustomer Price\tParent Identifier",
        "app.sku\t1F\t3\t0\tEUR\tDE\tEUR\t42\t0\t ",
        "app.sku\t1F\t2\t0\tEUR\tDE\tEUR\t42\t0\t ",
        "app.sku\t7\t9\t0\tEUR\tDE\tEUR\t42\t0\t ",
        "pro\tIA1\t2\t3.5\tEUR\tDE\tEUR\t77\t4.99\tapp.sku",
        "pro\tIA1\t-1\t3.5\tEUR\tDE\tEUR\t77\t-4.99\tapp.sku",
        "pro\tIA1\t5\t4\tUSD\tUS\tUSD\t77\t5.99\tapp.sku",
        "other\t1\t8\t0\tEUR\tDE\tEUR\t99\t0\t "
    ].joined(separator: "\n")

    func testSumsAnAppWithItsInAppPurchasesPerCurrency() {
        let summary = SalesSummary(SalesReport.rows(tsv: Self.report), appID: "42", sku: "app.sku")
        XCTAssertEqual(summary.units(.download), 5)
        XCTAssertEqual(summary.units(.update), 9)
        XCTAssertEqual(summary.units(.inApp), 6)
        XCTAssertEqual(summary.proceeds["EUR"]!, 3.5, accuracy: 0.001)
        XCTAssertEqual(summary.proceeds["USD"]!, 20, accuracy: 0.001)
        XCTAssertEqual(summary.sales["EUR"]!, 4.99, accuracy: 0.001)
        XCTAssertEqual(summary.currencies(proceeds: true), ["USD", "EUR"])
        XCTAssertEqual(summary.byCountry.map(\.country), ["DE", "US"])
    }

    func testReadsGzipReports() throws {
        var gzip = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3])
        gzip.append(try (Data(Self.report.utf8) as NSData).compressed(using: .zlib) as Data)
        gzip.append(Data(count: 8))
        XCTAssertEqual(try SalesReport.text(from: gzip), Self.report)
    }

    func testPeriodsFollowPacificTimeAndCoverUnpublishedMonths() throws {
        // 2 January, 03:00 UTC is still 1 January in California.
        let now = try Date("2026-01-02T03:00:00Z", strategy: .iso8601)
        let month = SalesRange.month.buckets(now: now)
        XCTAssertEqual(month.count, 30)
        XCTAssertEqual(month.last?.periods.first?.date, "2025-12-31")

        let year = SalesRange.year.buckets(now: now)
        XCTAssertEqual(year.count, 12)
        XCTAssertEqual(year[10].periods.first?.date, "2025-12")
        XCTAssertEqual(year[10].periods.first?.fallback.count, 31)
        XCTAssertTrue(year[11].periods.isEmpty)

        let all = SalesRange.all.buckets(now: now)
        XCTAssertEqual(all[4].periods.first?.id, "YEARLY:2025")
        XCTAssertEqual(all[4].periods.first?.fallback.count, 12)
    }

    func testMissingReportsAreNotErrors() async throws {
        let transport = Recorder { _ in (Data(#"{"errors":[{"detail":"There were no sales"}]}"#.utf8), 404) }
        let client = AppStoreConnectClient(credentials: credentials, transport: transport)
        let rows = try await client.salesReport(vendorNumber: "8", period: SalesPeriod(frequency: .daily, date: "2026-01-01"))
        XCTAssertNil(rows)
        XCTAssertEqual(transport.requests[0].value(forHTTPHeaderField: "Accept"), "application/a-gzip")
        XCTAssertTrue(transport.requests[0].url!.query()!.contains("filter%5BvendorNumber%5D=8"))
    }

    func testReadsReviewsWithTheirReplies() async throws {
        let transport = Recorder { _ in (Data("""
            {"data":[
             {"type":"customerReviews","id":"a","attributes":{"rating":5,"title":"Great","body":"Love it","reviewerNickname":"n","createdDate":"2026-12-01T10:00:00-08:00","territory":"DEU"},"relationships":{"response":{"data":{"type":"customerReviewResponses","id":"r"}}}},
             {"type":"customerReviews","id":"b","attributes":{"rating":2},"relationships":{"response":{}}}
            ],"included":[{"type":"customerReviewResponses","id":"r","attributes":{"responseBody":"Thanks","state":"PENDING_PUBLISH"}}]}
            """.utf8), 200) }
        let reviews = try await AppStoreConnectClient(credentials: credentials, transport: transport).reviews(appID: "42")
        XCTAssertEqual(reviews.map(\.id), ["a", "b"])
        XCTAssertEqual(reviews[0].response?.body, "Thanks")
        XCTAssertEqual(reviews[0].response?.isPending, true)
        XCTAssertNil(reviews[1].response)
    }

    func testRepliesToOneReview() async throws {
        let transport = Recorder { _ in (Data(#"{"data":{"type":"customerReviewResponses","id":"r","attributes":{"responseBody":"Thanks"}}}"#.utf8), 201) }
        let response = try await AppStoreConnectClient(credentials: credentials, transport: transport).reply(to: "a", body: "Thanks")
        XCTAssertEqual(response.id, "r")
        let request = transport.requests[0]
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path(), "/v1/customerReviewResponses")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: [String: Any]])
        XCTAssertEqual((sent["data"]?["attributes"] as? [String: String])?["responseBody"], "Thanks")
    }
}
