import Foundation
import XCTest
@testable import IntegrationModels

final class BranchesRouteTests: XCTestCase {
    func testRoundTripAndScope() {
        let route = BranchesRoute(kind: .repository, stableKey: "private/fixture")
        XCTAssertEqual(BranchesRoute(url: route.url), route)
        XCTAssertFalse(route.url.absoluteString.contains("fixture"))
        XCTAssertNotEqual(route, BranchesRoute(kind: .app, stableKey: "private/fixture"))
    }

    func testRejectUnrecognizedAndDecoratedRoutes() throws {
        let base = BranchesRoute(kind: .app, stableKey: "fixture").url.absoluteString
        for text in [base + "?edit=1", base + "#fragment", base + "/", base + "/delete",
                     base.replacingOccurrences(of: "//app", with: "//user@app"),
                     base.replacingOccurrences(of: "//app", with: "//delete")] {
            XCTAssertNil(BranchesRoute(url: try XCTUnwrap(URL(string: text))))
        }
    }
}
