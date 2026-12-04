import XCTest
@testable import FreeMount

final class S3ConnectionVerificationTests: XCTestCase {
    func testChangesInvalidateVerificationAndIgnoreStaleResponse() {
        var state = S3ConnectionVerification()
        let old = state.begin()
        XCTAssertFalse(state.canSave)
        state.invalidate()
        state.finish(.success("Old response"), revision: old)
        XCTAssertFalse(state.canSave)
        let current = state.begin()
        state.finish(.success("Verified"), revision: current)
        XCTAssertTrue(state.canSave)
        state.invalidate()
        XCTAssertFalse(state.canSave)
    }

    func testFailureDoesNotAllowSave() {
        var state = S3ConnectionVerification()
        let revision = state.begin()
        state.finish(.failure("Denied"), revision: revision)
        XCTAssertFalse(state.canSave)
    }
}
