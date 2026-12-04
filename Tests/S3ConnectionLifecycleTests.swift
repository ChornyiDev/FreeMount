import XCTest
@testable import FreeMount

final class S3ConnectionLifecycleTests: XCTestCase {
    func testSupersededCredentialReplacementDoesNotPublish() async throws {
        let coordinator = S3CredentialReplacementCoordinator()
        let record = S3LifecycleRecorder()
        let old = await coordinator.begin(account: "account")
        let current = await coordinator.begin(account: "account")
        do {
            try await coordinator.commit(account: "account", revision: old) { await record.append("old") }
            XCTFail("A superseded replacement must report failure")
        } catch S3CredentialReplacementError.superseded { }
        try await coordinator.commit(account: "account", revision: current) { await record.append("new") }
        let values = await record.values
        XCTAssertEqual(values, ["new"])
    }

    func testDismissedNewConnectionDoesNotPublishAndNeedsCredentialCleanup() {
        var lifecycle = S3ConnectionLifecycle()
        XCTAssertTrue(lifecycle.isActive)
        lifecycle.dismiss()
        XCTAssertFalse(lifecycle.isActive)
    }

    func testDismissedConnectionCleansCredentialAndReportsCleanupFailure() async {
        let recorder = S3LifecycleRecorder()
        await S3ConnectionLifecycle.discardCredential(cleanup: {
            await recorder.append("cleanup")
            throw CancellationError()
        }, reportCleanupFailure: { await recorder.append("reported") })
        let values = await recorder.values
        XCTAssertEqual(values, ["cleanup", "reported"])
    }

}

private actor S3LifecycleRecorder {
    private(set) var values: [String] = []
    func append(_ value: String) { values.append(value) }
}
