import CryptoKit
import XCTest
@testable import ReleaseServices

final class AvailabilityTests: XCTestCase {
    private struct Store: HTTPTransport {
        let available: Bool

        func send(_ request: URLRequest) async throws -> (Data, Int) {
            let path = request.url!.path()
            if path == "/v1/apps/new/appAvailabilityV2" { return (Data("{}".utf8), 404) }
            if path.hasSuffix("appAvailabilityV2") { return (Data(#"{"data":{"id":"a1"}}"#.utf8), 200) }
            return (Data(#"{"data":[{"attributes":{"available":false}},{"attributes":{"available":\#(available)}}]}"#.utf8), 200)
        }
    }

    private func removed(_ appID: String, available: Bool) async throws -> Bool {
        let credentials = AppStoreCredentials(issuerID: "issuer", keyID: "key", privateKey: P256.Signing.PrivateKey().pemRepresentation)
        return try await AppStoreConnectClient(credentials: credentials, transport: Store(available: available)).isRemovedFromSale(appID: appID)
    }

    func testOnlyAppsSoldNowhereAreRemoved() async throws {
        let gone = try await removed("1", available: false)
        let sold = try await removed("1", available: true)
        let new = try await removed("new", available: false)
        XCTAssertEqual([gone, sold, new], [true, false, false])
    }
}

final class ReleaseHistoryTests: XCTestCase {
    func testOnlyStatesAfterAReleaseCount() {
        XCTAssertTrue(["READY_FOR_SALE", "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "DEVELOPER_REMOVED_FROM_SALE"].allSatisfy(AppStoreVersion.wasReleased))
        XCTAssertFalse(["PREPARE_FOR_SUBMISSION", "WAITING_FOR_REVIEW", "REJECTED", "PENDING_DEVELOPER_RELEASE"].contains(where: AppStoreVersion.wasReleased))
    }
}

final class ExpiredReportTests: XCTestCase {
    private struct Expired: HTTPTransport {
        func send(_ request: URLRequest) async throws -> (Data, Int) {
            (Data(#"{"errors":[{"detail":"Report is no longer available."}]}"#.utf8), 410)
        }
    }

    /// One expired report must not stop the others from loading.
    func testAnExpiredReportCountsAsMissing() async throws {
        let credentials = AppStoreCredentials(issuerID: "issuer", keyID: "key", privateKey: P256.Signing.PrivateKey().pemRepresentation)
        let client = AppStoreConnectClient(credentials: credentials, transport: Expired())
        let rows = try await client.salesReport(vendorNumber: "1", period: SalesPeriod(frequency: .monthly, date: "2025-01"))
        XCTAssertNil(rows)
    }
}
