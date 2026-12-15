import XCTest
@testable import ReleaseServices

final class FreePlanTests: XCTestCase {
    func testOneTimeBuyersKeepEverything() {
        func bought(_ version: String, mac: Bool = true, production: Bool = true) -> Bool {
            FreePlan.boughtOneTimeVersion(originalVersion: version, boughtOnMac: mac, isProduction: production)
        }
        XCTAssertTrue(bought("1.0"))
        XCTAssertTrue(bought("2026.1"))
        XCTAssertFalse(bought("2026.2"))
        XCTAssertFalse(bought("2026.10"))
        XCTAssertFalse(bought("2027.1"))
        // iOS reports build numbers; test environments report "1.0".
        XCTAssertFalse(bought("6", mac: false))
        XCTAssertFalse(bought("1.0", production: false))
    }

    func testMarketingVersionsUseNumericComparisonAndRejectMalformedValues() {
        XCTAssertEqual(FreePlan.compareVersions("2026.10", "2026.2"), .orderedDescending)
        XCTAssertEqual(FreePlan.compareVersions("2026.2.0", "2026.2"), .orderedSame)
        XCTAssertEqual(FreePlan.compareVersions("not-a-version", "2026.2"), .orderedSame)
        XCTAssertFalse(FreePlan.boughtOneTimeVersion(originalVersion: "not-a-version", boughtOnMac: true, isProduction: true))
    }

    func testTheFreeRepositoryNeverChanges() {
        func canAdd(_ key: String?, _ existing: [String], chosen: String?) -> Bool {
            FreePlan.canAdd(key, to: existing, chosen: chosen)
        }
        XCTAssertTrue(canAdd("git:a", [], chosen: nil))
        XCTAssertFalse(canAdd("git:b", ["git:a"], chosen: nil))
        // Removing the free one does not free the place for another.
        XCTAssertFalse(canAdd("git:b", [], chosen: "git:a"))
        XCTAssertTrue(canAdd("git:a", [], chosen: "git:a"))
        XCTAssertTrue(canAdd(nil, [], chosen: "git:a"))
        XCTAssertFalse(canAdd(nil, ["git:a"], chosen: "git:a"))

        XCTAssertEqual(FreePlan.allowed(["a"], chosen: nil), "a")
        XCTAssertNil(FreePlan.allowed(["a", "b"], chosen: nil))
        XCTAssertEqual(FreePlan.allowed(["a", "b"], chosen: "b"), "b")
        XCTAssertEqual(FreePlan.allowed(["a"], chosen: "gone"), "gone")
    }

    func testTheFreeAppNeverChanges() {
        func canLink(_ key: String, _ app: String, _ linked: [String: String], chosen: String?) -> Bool {
            FreePlan.canLink(key, appID: app, linked: linked, chosen: chosen)
        }
        XCTAssertTrue(canLink("git:a", "1", [:], chosen: nil))
        XCTAssertFalse(canLink("git:b", "2", ["git:a": "1"], chosen: "1"))
        XCTAssertFalse(canLink("git:a", "2", ["git:a": "1"], chosen: "1"))
        XCTAssertFalse(canLink("git:b", "2", [:], chosen: "1"))
        XCTAssertTrue(canLink("git:b", "1", [:], chosen: "1"))
    }
}
