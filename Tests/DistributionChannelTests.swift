import Foundation
import XCTest
@testable import LibraryServices
@testable import ReleaseServices

final class DistributionChannelTests: XCTestCase {
    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> RemoteRelease {
        RemoteRelease(tag: tag, name: tag, body: "", isDraft: draft, isPrerelease: prerelease, date: nil, webURL: nil)
    }

    func testNewerDraftIsTheNextVersion() {
        let status = GitReleaseStatus(releases: [release("v1.5", draft: true), release("v1.4"), release("v1.3")])
        XCTAssertEqual(status.liveVersion, "1.4")
        XCTAssertEqual(status.nextVersion, "1.5")
        XCTAssertTrue(status.nextIsDraft)
    }

    func testOlderPrereleaseIsNotTheNextVersion() {
        let status = GitReleaseStatus(releases: [release("v1.4"), release("v1.4-beta", prerelease: true)])
        XCTAssertEqual(status.liveVersion, "1.4")
        XCTAssertNil(status.nextVersion)
    }

    func testOnlyPrereleases() {
        let status = GitReleaseStatus(releases: [release("nightly", prerelease: true)])
        XCTAssertNil(status.liveVersion)
        XCTAssertEqual(status.nextVersion, "nightly")
        XCTAssertFalse(status.nextIsDraft)
    }

    func testTypedLinks() {
        XCTAssertEqual(DistributionChannel(kind: .website, link: "example.com/app").webURL?.absoluteString, "https://example.com/app")
        XCTAssertNil(DistributionChannel(kind: .website, link: "file:///etc/hosts").webURL)
        XCTAssertNil(DistributionChannel(kind: .website).webURL)
    }

    func testPlayPackage() {
        XCTAssertEqual(DistributionChannel(kind: .googlePlay, link: "play.google.com/store/apps/details?id=com.example.app").playPackage, "com.example.app")
        var channel = DistributionChannel(kind: .googlePlay, link: "https://play.google.com/store/apps/details?id=com.example.app")
        channel.packageName = "de.example.other"
        XCTAssertEqual(channel.playPackage, "de.example.other")
        XCTAssertNil(DistributionChannel(kind: .website, link: "https://play.google.com/store/apps/details?id=com.example.app").playPackage)
    }

    func testChannelSavedWithoutPackageNameStillLoads() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"googlePlay","name":"","link":"","liveVersion":"1.3","nextVersion":"","nextState":"testing"}"#
        XCTAssertNil(try JSONDecoder().decode(DistributionChannel.self, from: Data(json.utf8)).packageName)
    }

    @MainActor
    func testChannelsAreStoredRekeyedAndRemoved() throws {
        let library = try LibraryDatabase.inMemory()
        let channels = [
            DistributionChannel(kind: .gitReleases),
            DistributionChannel(kind: .googlePlay, liveVersion: "1.3", nextVersion: "1.4", nextState: .waitingForReview),
        ]
        library.setChannels(channels, for: "/old")
        library.rekey("/old", to: "git:github.com/a/b")
        XCTAssertEqual(library.snapshot().channels, ["git:github.com/a/b": channels])
        library.setChannels([], for: "git:github.com/a/b")
        XCTAssertTrue(library.snapshot().channels.isEmpty)
    }
}
