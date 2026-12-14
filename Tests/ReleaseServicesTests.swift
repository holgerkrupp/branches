import CryptoKit
import Foundation
import XCTest
@testable import ReleaseServices

private final class MockTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [URLRequest] = []
    private let respond: @Sendable (URL) -> (String, Int)

    init(_ respond: @escaping @Sendable (URL) -> (String, Int)) { self.respond = respond }

    var requests: [URLRequest] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { recorded.append(request) }
        let (body, status) = respond(request.url!)
        return (Data(body.utf8), status)
    }
}

final class ReleaseServicesTests: XCTestCase {
    private let key = P256.Signing.PrivateKey()
    private var credentials: AppStoreCredentials {
        AppStoreCredentials(issuerID: "issuer", keyID: "KEY123", privateKey: key.pemRepresentation)
    }
    private let mapping = AppStoreMapping(appID: "42", appName: "Demo", platform: .iOS)

    private func decode(_ part: Substring) throws -> Data {
        var value = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while value.count % 4 != 0 { value += "=" }
        return try XCTUnwrap(Data(base64Encoded: value))
    }

    func testTokenIsAValidES256JWT() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let token = try AppStoreConnectToken.make(credentials, now: now)
        let parts = token.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        let header = try XCTUnwrap(JSONSerialization.jsonObject(with: decode(parts[0])) as? [String: Any])
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: decode(parts[1])) as? [String: Any])
        XCTAssertEqual(header["alg"] as? String, "ES256")
        XCTAssertEqual(header["kid"] as? String, "KEY123")
        XCTAssertEqual(payload["aud"] as? String, "appstoreconnect-v1")
        XCTAssertEqual(payload["iss"] as? String, "issuer")
        XCTAssertEqual(payload["exp"] as? Int, 1_000_900)
        let signature = try P256.Signing.ECDSASignature(rawRepresentation: decode(parts[2]))
        XCTAssertTrue(key.publicKey.isValidSignature(signature, for: Data("\(parts[0]).\(parts[1])".utf8)))

        XCTAssertThrowsError(try AppStoreConnectToken.make(.init(issuerID: "i", keyID: "k", privateKey: "nonsense")))
    }

    private func transport(state: String) -> MockTransport {
        MockTransport { url in
            if url.path.hasSuffix("/appStoreVersions") {
                return ("""
                {"data":[
                 {"type":"appStoreVersions","id":"v2","attributes":{"versionString":"1.1","appVersionState":"\(state)","createdDate":"2026-03-01T10:00:00-07:00"},
                  "relationships":{"build":{"data":{"type":"builds","id":"b2"}}}},
                 {"type":"appStoreVersions","id":"v1","attributes":{"versionString":"1.0","appVersionState":"READY_FOR_DISTRIBUTION","createdDate":"2026-01-01T10:00:00-07:00"}}
                ],"included":[{"type":"builds","id":"b2","attributes":{"version":"7","uploadedDate":"2026-03-02T09:00:00-07:00"}}]}
                """, 200)
            }
            return ("""
            {"data":[{"type":"builds","id":"b3","attributes":{"version":"8","uploadedDate":"2026-03-05T09:00:00-07:00"},
              "relationships":{"preReleaseVersion":{"data":{"type":"preReleaseVersions","id":"p"}}}}],
             "included":[{"type":"preReleaseVersions","id":"p","attributes":{"version":"1.1"}}]}
            """, 200)
        }
    }

    func testSynchronizationParsesStatusAndRecordsTransitionDays() async throws {
        let first = Date(timeIntervalSince1970: 2_000_000_000)
        let initial = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "WAITING_FOR_REVIEW")))
            .synchronize(["repo": mapping], previous: [:], now: first)
        let status = try XCTUnwrap(initial.statuses["repo"])
        XCTAssertEqual(status.current?.versionString, "1.1")
        XCTAssertEqual(status.current?.buildNumber, "7")
        XCTAssertEqual(status.live?.versionString, "1.0")
        XCTAssertEqual(status.newerBuild?.buildNumber, "8")
        // First sync: fall back to the build's upload date.
        XCTAssertEqual(status.statusChangedDate, status.current?.uploadedDate)
        XCTAssertTrue(initial.changed.isEmpty)

        let unchanged = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "WAITING_FOR_REVIEW")))
            .synchronize(["repo": mapping], previous: initial.statuses, now: first.addingTimeInterval(60))
        XCTAssertTrue(unchanged.changed.isEmpty)
        XCTAssertEqual(unchanged.statuses["repo"]?.history.count, 1)

        let later = first.addingTimeInterval(86_400)
        let review = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "IN_REVIEW")))
            .synchronize(["repo": mapping], previous: unchanged.statuses, now: later)
        XCTAssertEqual(review.changed, ["repo"])
        XCTAssertEqual(review.statuses["repo"]?.statusChangedDate, later)
    }

    func testUnlinkedRepositoriesCauseNoRequests() async {
        let transport = transport(state: "IN_REVIEW")
        let result = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport))
            .synchronize([:], previous: [:])
        XCTAssertTrue(transport.requests.isEmpty)
        XCTAssertTrue(result.statuses.isEmpty)
    }

    func testErrorsAreReportedAndPaginationNeverLeavesAppleHost() async {
        let rejected = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: MockTransport { _ in ("{}", 401) }))
            .synchronize(["repo": mapping], previous: [:])
        XCTAssertEqual(rejected.errors["repo"], AppStoreConnectError.unauthorized.errorDescription)

        let transport = MockTransport { _ in (#"{"data":[],"links":{"next":"https://evil.example/v1/apps"}}"#, 200) }
        do {
            _ = try await AppStoreConnectClient(credentials: credentials, transport: transport).apps()
            XCTFail("Expected failure")
        } catch {
            XCTAssertEqual(error as? AppStoreConnectError, .invalidResponse)
        }
        XCTAssertEqual(transport.requests.count, 1)
    }

    func testCountsCommitsSinceTheLiveReleaseTag() async throws {
        let repository = try await TemporaryRepository(files: ["a": "1"])
        defer { repository.remove() }
        try await repository.git(["tag", "v1.0"])
        try repository.write(["a": "2"])
        try await repository.commit("Fix bug")
        try repository.write(["a": "3"])
        try await repository.commit("Add feature")

        let service = UnshippedCommitsService()
        let live = AppStoreVersion(versionString: "1.0", state: "READY_FOR_SALE")
        let result = await service.unshipped(at: repository.url, isRemote: false, branch: "main", mapping: mapping, live: live)

        guard case let .commits(unshipped) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(unshipped.count, 2)
        XCTAssertEqual(unshipped.commits.map(\.message), ["Add feature", "Fix bug"])

        let missing = await service.unshipped(at: repository.url, isRemote: false, branch: "main", mapping: mapping,
                                              live: AppStoreVersion(versionString: "9", state: "READY_FOR_SALE"))
        XCTAssertEqual(missing, .tagNotFound("v9"))
        let unreleased = await service.unshipped(at: repository.url, isRemote: false, branch: "main", mapping: mapping, live: nil)
        XCTAssertEqual(unreleased, .noLiveRelease)
    }

    func testGitHubRepositoryNames() async throws {
        XCTAssertEqual(GitHubClient.fullName(of: URL(string: "https://github.com/a/b")), "a/b")
        XCTAssertNil(GitHubClient.fullName(of: URL(string: "https://gitlab.com/a/b")))
        let transport = MockTransport { _ in (#"[{"full_name":"a/b","fork":true,"archived":false,"clone_url":"https://github.com/a/b.git"}]"#, 200) }
        let repositories = try await GitHubClient(token: "t", transport: transport).repositories()
        XCTAssertEqual(repositories.map(\.isFork), [true])
    }
}

extension ReleaseServicesTests {
    func testSummarySalesReportRequestAndErrors() async throws {
        let period = SalesPeriod.periods(year: 2024, today: Date(timeIntervalSince1970: 1_750_000_000), annual: true)[0]
        let transport = MockTransport { _ in ("", 404) }
        let client = AppStoreConnectClient(credentials: credentials, transport: transport)
        let missing = try await client.sales(vendor: "123", period: period)
        XCTAssertNil(missing)
        let request = try XCTUnwrap(transport.requests.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.host, "api.appstoreconnect.apple.com")
        XCTAssertEqual(request.url?.path, "/v1/salesReports")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/a-gzip")
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") }), [
            "filter[frequency]": "YEARLY", "filter[reportDate]": "2024-01-01", "filter[reportType]": "SALES",
            "filter[reportSubType]": "SUMMARY", "filter[version]": "1_0", "filter[vendorNumber]": "123"
        ])
        let denied = AppStoreConnectClient(credentials: credentials, transport: MockTransport { _ in ("", 403) })
        do {
            _ = try await denied.sales(vendor: "123", period: period)
            XCTFail("Reporting permission denial must be distinguishable from missing reports")
        } catch SalesError.access {}
    }
}
