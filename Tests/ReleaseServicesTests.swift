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

    func testVersionIDsAndMetadataLimitsAreBackwardCompatible() throws {
        let old = try JSONDecoder().decode(AppStoreVersion.self, from: Data(#"{"versionString":"1.0","state":"READY_FOR_SALE"}"#.utf8))
        XCTAssertNil(old.id)
        XCTAssertNotNil(AppStoreMetadataValidation.error(for: .whatsNew, value: String(repeating: "x", count: 4_001)))
        XCTAssertNotNil(AppStoreMetadataValidation.error(for: .promotionalText, value: String(repeating: "x", count: 171)))
        XCTAssertNotNil(AppStoreMetadataValidation.error(for: .keywords, value: String(repeating: "é", count: 51)))
    }

    func testReleaseCommitSelectionFiltersNoiseAndReportsBudgetOmissions() {
        let commits = [
            UnshippedCommit(id: "1", author: "a", date: "2026-12-01", message: "Fix checkout crash"),
            UnshippedCommit(id: "2", author: "a", date: "2026-12-02", message: "Merge branch feature"),
            UnshippedCommit(id: "3", author: "a", date: "2026-12-03", message: "Bump version to 2.0"),
            UnshippedCommit(id: "4", author: "a", date: "2026-12-04", message: "Improve onboarding")
        ]
        let selection = ReleaseCommitFilter.select(commits, budget: 40)
        XCTAssertEqual(selection.included.map(\.id), ["1"])
        XCTAssertEqual(selection.omittedCount, 3)
        XCTAssertTrue(selection.omittedReasons.contains("merge, version bump, test, or maintenance commits"))
        XCTAssertTrue(selection.omittedReasons.contains("context budget"))
    }

    func testScreenshotValidationRejectsUnsupportedFilesAndDimensions() {
        XCTAssertNil(ScreenshotValidation.error(for: .init(fileName: "one.png", displayType: "APP_IPHONE_67", width: 1290, height: 2796)))
        XCTAssertNotNil(ScreenshotValidation.error(for: .init(fileName: "one.gif", displayType: "APP_IPHONE_67", width: 1290, height: 2796)))
        XCTAssertNotNil(ScreenshotValidation.error(for: .init(fileName: "one.jpg", displayType: "APP_IPHONE_67", width: 0, height: 2796)))
    }

    func testLocalizationFieldLookupSupportsStaleStateChecks() {
        let localization = AppStoreVersionLocalization(id: "l", locale: "en-US", whatsNew: "old")
        XCTAssertEqual(localization.value(for: .whatsNew), "old")
        XCTAssertNil(localization.value(for: .description))
    }

    func testReadinessSeparatesMetadataScreenshotsBuildAndSubmission() {
        let version = AppStoreVersion(id: "v", versionString: "2.0", state: "PREPARE_FOR_SUBMISSION")
        let readiness = ReleaseReadiness.evaluate(version: version, localizations: [], build: nil, screenshotCount: 0)
        XCTAssertFalse(readiness.isReady)
        XCTAssertFalse(readiness.metadata.isEmpty)
        XCTAssertFalse(readiness.screenshots.isEmpty)
        XCTAssertFalse(readiness.build.isEmpty)
        XCTAssertTrue(readiness.submission.isEmpty)
    }

    func testReleaseDraftStoreRoundTripsAndKeepsSourceBasis() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = ReleaseDraftStore(directory: directory)
        let draft = ReleaseDraft(appID: "a", platform: .iOS, versionID: "v", locale: "en-US", text: "Fixes", sourceCommitIDs: ["1"], omittedCommitCount: 2)
        try store.save(draft)
        XCTAssertEqual(store.load(draft.id), draft)
        store.remove(draft.id)
        XCTAssertNil(store.load(draft.id))
    }
    private let key = P256.Signing.PrivateKey()
    private var credentials: AppStoreCredentials {
        AppStoreCredentials(issuerID: "issuer", keyID: "KEY123", privateKey: key.pemRepresentation)
    }
    private let mapping = AppStoreMapping(appID: "42", appName: "Demo")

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

    /// iOS and macOS releases arrive in one version list; only iOS is among the recent
    /// builds, so macOS builds have to be asked for separately.
    private func transport(state: String) -> MockTransport {
        MockTransport { url in
            if url.path.hasSuffix("/appStoreVersions") {
                return ("""
                {"data":[
                 {"type":"appStoreVersions","id":"v2","attributes":{"platform":"IOS","versionString":"1.1","appVersionState":"\(state)","createdDate":"2026-03-01T10:00:00-07:00"},
                  "relationships":{"build":{"data":{"type":"builds","id":"b2"}}}},
                 {"type":"appStoreVersions","id":"v1","attributes":{"platform":"IOS","versionString":"1.0","appVersionState":"READY_FOR_DISTRIBUTION","createdDate":"2026-01-01T10:00:00-07:00"}},
                 {"type":"appStoreVersions","id":"m1","attributes":{"platform":"MAC_OS","versionString":"0.9","appVersionState":"READY_FOR_DISTRIBUTION","createdDate":"2026-02-01T10:00:00-07:00"}}
                ],"included":[{"type":"builds","id":"b2","attributes":{"version":"7","uploadedDate":"2026-03-02T09:00:00-07:00"}}]}
                """, 200)
            }
            if url.query()?.contains("MAC_OS") == true {
                return (#"{"data":[{"type":"builds","id":"m","attributes":{"version":"3","uploadedDate":"2026-02-01T09:00:00-07:00"}}]}"#, 200)
            }
            return ("""
            {"data":[{"type":"builds","id":"b3","attributes":{"version":"8","uploadedDate":"2026-03-05T09:00:00-07:00"},
              "relationships":{"preReleaseVersion":{"data":{"type":"preReleaseVersions","id":"p"}}}}],
             "included":[{"type":"preReleaseVersions","id":"p","attributes":{"platform":"IOS","version":"1.1"}}]}
            """, 200)
        }
    }

    func testDetectsEveryPlatformAndRecordsTransitionDays() async throws {
        let first = Date(timeIntervalSince1970: 2_000_000_000)
        let initial = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "WAITING_FOR_REVIEW")))
            .synchronize(["repo": mapping], previous: [:], now: first)
        let status = try XCTUnwrap(initial.statuses["repo"])
        XCTAssertEqual(status.platforms.map(\.platform), [.iOS, .macOS])
        let iOS = try XCTUnwrap(status[.iOS])
        XCTAssertEqual(iOS.current?.versionString, "1.1")
        XCTAssertEqual(iOS.current?.buildNumber, "7")
        XCTAssertEqual(iOS.live?.versionString, "1.0")
        XCTAssertEqual(iOS.newerBuild?.buildNumber, "8")
        XCTAssertEqual(status[.macOS]?.live?.versionString, "0.9")
        XCTAssertEqual(status[.macOS]?.latestBuild?.buildNumber, "3")
        // First sync: fall back to the build's upload date.
        XCTAssertEqual(iOS.statusChangedDate, iOS.current?.uploadedDate)
        XCTAssertTrue(initial.changed.isEmpty)

        let unchanged = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "WAITING_FOR_REVIEW")))
            .synchronize(["repo": mapping], previous: initial.statuses, now: first.addingTimeInterval(60))
        XCTAssertTrue(unchanged.changed.isEmpty)
        XCTAssertEqual(unchanged.statuses["repo"]?[.iOS]?.history.count, 1)

        let later = first.addingTimeInterval(86_400)
        let review = await ReleaseSynchronizer(client: .init(credentials: credentials, transport: transport(state: "IN_REVIEW")))
            .synchronize(["repo": mapping], previous: unchanged.statuses, now: later)
        XCTAssertEqual(review.changed, [.init(key: "repo", platform: .iOS)])
        XCTAssertEqual(review.statuses["repo"]?[.iOS]?.statusChangedDate, later)
        XCTAssertEqual(review.statuses["repo"]?[.macOS]?.history, unchanged.statuses["repo"]?[.macOS]?.history)
    }

    func testSinglePlatformCacheKeepsItsHistory() throws {
        let cached = #"{"appID":"42","platform":"MAC_OS","fetchedAt":0,"history":[{"versionString":"1.0","state":"IN_REVIEW","date":0}]}"#
        let status = try JSONDecoder().decode(AppStoreStatus.self, from: Data(cached.utf8))
        XCTAssertEqual(status.platforms.map(\.platform), [.macOS])
        XCTAssertEqual(status[.macOS]?.history.count, 1)
        XCTAssertEqual(try JSONDecoder().decode(AppStoreStatus.self, from: JSONEncoder().encode(status)), status)

        let oldMapping = #"{"appID":"42","appName":"Demo","platform":"IOS","tagFormat":"v{version}"}"#
        XCTAssertEqual(try JSONDecoder().decode(AppStoreMapping.self, from: Data(oldMapping.utf8)), mapping)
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
        XCTAssertEqual(missing, .releaseNotFound(tag: "v9", version: "9"))
        let unreleased = await service.unshipped(at: repository.url, isRemote: false, branch: "main", mapping: mapping, live: nil)
        XCTAssertEqual(unreleased, .noLiveRelease)
    }

    func testCommitSubjectsThatAnnounceAVersion() {
        let matches = ReleaseCommitFinder.matcher(for: "1.2")
        for subject in ["Release 1.2", "v1.2", "1.2 (14)", "Version 1.2.0", "[1.2] Polish", "chore(release): 1.2",
                        "Bump version to 1.2", "Bumped to v1.2", "Prepare for release 1.2", "New icon, release 1.2"] {
            XCTAssertTrue(matches(subject), subject)
        }
        for subject in ["Release 1.2.1", "Release 11.2", "Release 1.20", "Bump swift-syntax to 1.2",
                        "Fix crash seen in 1.2", "Require macOS 11.2", "v1.2.3"] {
            XCTAssertFalse(matches(subject), subject)
        }
    }

    func testFallsBackToCommitMessageThenProjectVersion() async throws {
        func project(_ version: String) -> String { "\t\tMARKETING_VERSION = \(version);\n" }
        func plist(_ version: String) -> String {
            "<dict>\n<key>CFBundleShortVersionString</key>\n<string>\(version)</string>\n</dict>\n"
        }
        let repository = try await TemporaryRepository(files: ["App.xcodeproj/project.pbxproj": project("1.0"), "Info.plist": plist("5.0")])
        defer { repository.remove() }
        try repository.write(["App.xcodeproj/project.pbxproj": project("2.0")])
        try await repository.commit("Raise project version")
        try repository.write(["Info.plist": plist("6.0")])
        try await repository.commit("Plist update")
        try repository.write(["notes": "a"])
        try await repository.commit("Release 3.0")
        try repository.write(["notes": "b"])
        try await repository.commit("Later work")

        func unshipped(_ version: String) async -> UnshippedCommits? {
            let state = await UnshippedCommitsService().unshipped(
                at: repository.url, isRemote: false, branch: "main", mapping: mapping,
                live: AppStoreVersion(versionString: version, state: "READY_FOR_SALE"))
            if case let .commits(value) = state { return value }
            return nil
        }

        let message = await unshipped("3.0")
        XCTAssertEqual(message?.source, .commitMessage)
        XCTAssertEqual(message?.count, 1)
        let pbxproj = await unshipped("2.0")
        XCTAssertEqual(pbxproj?.source, .projectFile)
        XCTAssertEqual(pbxproj?.count, 3)
        let info = await unshipped("6.0")
        XCTAssertEqual(info?.source, .projectFile)
        XCTAssertEqual(info?.count, 2)
        let unknown = await unshipped("9.0")
        XCTAssertNil(unknown)

        // A tag still wins over both.
        try await repository.git(["tag", "v3.0"])
        let tagged = await unshipped("3.0")
        XCTAssertEqual(tagged?.source, .tag)
        XCTAssertEqual(tagged?.count, 0)
    }

    func testReleaseDatePrefersTheObservedDayItWentLive() {
        let uploaded = Date(timeIntervalSince1970: 100), seen = Date(timeIntervalSince1970: 500)
        let live = AppStoreVersion(versionString: "1.0", state: "READY_FOR_DISTRIBUTION", uploadedDate: uploaded)
        XCTAssertEqual(AppStorePlatformStatus(platform: .iOS, live: live).releaseDate, uploaded)
        let observed = AppStorePlatformStatus(platform: .iOS, live: live, history: [
            AppStoreTransition(versionString: "1.0", state: "IN_REVIEW", date: uploaded),
            AppStoreTransition(versionString: "1.0", state: "READY_FOR_DISTRIBUTION", date: seen)
        ])
        XCTAssertEqual(observed.releaseDate, seen)
        XCTAssertNil(AppStorePlatformStatus(platform: .iOS).releaseDate)
    }

    func testTagSuggestionsMergePlatformsNewestFirst() {
        func version(_ name: String, _ state: String, _ day: Double) -> AppStoreVersion {
            AppStoreVersion(versionString: name, state: state, createdDate: Date(timeIntervalSince1970: day))
        }
        let status = AppStoreStatus(appID: "42", fetchedAt: Date(), platforms: [
            AppStorePlatformStatus(platform: .iOS, recent: [version("1.2", "WAITING_FOR_REVIEW", 3), version("1.1", "READY_FOR_SALE", 1)]),
            AppStorePlatformStatus(platform: .macOS, current: version("1.2", "PREPARE_FOR_SUBMISSION", 2))
        ])
        let suggestions = status.tagSuggestions(for: mapping)
        XCTAssertEqual(suggestions.map(\.tag), ["v1.2", "v1.1"])
        XCTAssertEqual(suggestions.first?.detail, "iOS 1.2 · Waiting for Review, macOS 1.2 · Prepare for Submission")
    }

    func testGroupsHoldARepositoryOnceAndCanBeReordered() {
        var groups = [RepositoryGroup(name: "Tools"), RepositoryGroup(name: "Kids")]
        let tools = groups[0].id, kids = groups[1].id
        groups.move("a", to: tools)
        groups.move("a", to: kids)
        XCTAssertEqual(groups.group(of: "a")?.name, "Kids")
        XCTAssertTrue(groups[0].members.isEmpty)
        groups.move("a", to: UUID())
        XCTAssertEqual(groups.group(of: "a")?.id, kids)
        groups.shift(kids, by: -1)
        XCTAssertEqual(groups.map(\.name), ["Kids", "Tools"])
        groups.shift(kids, by: -1)
        XCTAssertEqual(groups.map(\.name), ["Kids", "Tools"])
        groups.move("a", to: nil)
        XCTAssertNil(groups.group(of: "a"))
    }

    func testFindsAppIconsInRecentBuilds() async throws {
        let transport = MockTransport { _ in ("""
            {"data":[
             {"type":"builds","id":"2","attributes":{"iconAssetToken":{"templateUrl":"https://img.example/new/{w}x{h}bb.{f}"}},"relationships":{"app":{"data":{"type":"apps","id":"42"}}}},
             {"type":"builds","id":"1","attributes":{"iconAssetToken":{"templateUrl":"https://img.example/old/{w}x{h}bb.{f}"}},"relationships":{"app":{"data":{"type":"apps","id":"42"}}}}
            ]}
            """, 200) }
        let icons = try await AppStoreConnectClient(credentials: credentials, transport: transport).appIcons()
        XCTAssertEqual(icons, ["42": URL(string: "https://img.example/new/128x128bb.png")!])
    }

    func testIssueTextShowsImagesAsLinksAndKeepsOnlyWebLinks() {
        let prepared = IssueMarkdown.prepare("a<!-- hidden -->\r\n<img width=\"8\" src=\"https://x/y.png\" />\n![shot](https://x/z.png)")
        XCTAssertEqual(prepared, "a\n[Image](https://x/y.png)\n[Image shot](https://x/z.png)")
        XCTAssertTrue(IssueMarkdown.isSafeLink(URL(string: "https://x")!))
        XCTAssertFalse(IssueMarkdown.isSafeLink(URL(string: "file:///etc/passwd")!))
        XCTAssertFalse(IssueMarkdown.isSafeLink(URL(string: "some-app://run")!))
    }

}
