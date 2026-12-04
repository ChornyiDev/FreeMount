import XCTest
@testable import FreeMount

final class S3HealthTests: XCTestCase {
    private let remote = RemoteConfig(name: "S3", provider: .s3, bucketOrRootPath: "bucket", keychainAccountKey: "fixture")

    func testSuccessfulProbeIsHealthy() async {
        let health = await S3ConnectionHealthChecker(probe: { _ in }).check(remote)
        XCTAssertTrue(health.isHealthy)
    }

    func testFailedProbeIsNotReportedAsUnknown() async {
        let health = await S3ConnectionHealthChecker(probe: { _ in throw CocoaError(.fileReadNoPermission) }).check(remote)
        XCTAssertNotNil(health.reason)
        XCTAssertFalse(health.isHealthy)
    }

    func testRegisteredS3ProviderPerformsHealthCheck() async {
        let missingCredential = RemoteConfig(name: "S3", provider: .s3, bucketOrRootPath: "bucket")
        let health = await ProviderRegistry.shared.checkHealth(for: missingCredential)
        XCTAssertNotNil(health.reason)
    }
}
