import XCTest
@testable import ReleaseServices

final class ReleaseStageTests: XCTestCase {
    func testStates() {
        XCTAssertEqual(ReleaseStage(state: "PREPARE_FOR_SUBMISSION"), .preparing)
        XCTAssertEqual(ReleaseStage(state: "WAITING_FOR_REVIEW"), .waiting)
        XCTAssertEqual(ReleaseStage(state: "IN_REVIEW"), .waiting)
        XCTAssertEqual(ReleaseStage(state: "METADATA_REJECTED"), .rejected)
        XCTAssertEqual(ReleaseStage(state: "INVALID_BINARY"), .rejected)
        XCTAssertEqual(ReleaseStage(state: "PENDING_DEVELOPER_RELEASE"), .other)
        XCTAssertEqual(ReleaseStage(state: "DEVELOPER_REJECTED"), .other)
        XCTAssertEqual(ReleaseStage(state: "SOMETHING_NEW"), .other)
    }

    func testAttention() {
        XCTAssertTrue(ReleaseStage.needsAttention("REJECTED"))
        XCTAssertTrue(ReleaseStage.needsAttention("PENDING_DEVELOPER_RELEASE"))
        XCTAssertFalse(ReleaseStage.needsAttention("PREPARE_FOR_SUBMISSION"))
        XCTAssertFalse(ReleaseStage.needsAttention("IN_REVIEW"))
        XCTAssertFalse(ReleaseStage.needsAttention("DEVELOPER_REJECTED"))
    }
}
