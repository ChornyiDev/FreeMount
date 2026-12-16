import XCTest
@testable import FreeMount

final class S3ProviderRegistrationTests: XCTestCase {
    func testRegistryCreatesS3BackendForSingleBucket() throws {
        XCTAssertNotNil(ProviderRegistry.shared.provider(for: .s3))
        let remote = RemoteConfig(name: "S3", provider: .s3, bucketOrRootPath: "test-bucket", keychainAccountKey: "fixture")
        let descriptor = try FileProviderConnectionDescriptor(remote: remote)
        XCTAssertEqual(descriptor.rootPath, "test-bucket")
        XCTAssertTrue(try ProviderRegistry.shared.makeBackend(for: descriptor) is S3FileProviderBackend)
    }

    func testDescriptorRejectsMalformedOrNonBucketRoots() {
        for root in ["", "/bucket", "bucket/", "bucket/child", "bucket//child", ".", "..", " bucket ", "bucket\\name"] {
            let remote = RemoteConfig(name: "S3", provider: .s3, bucketOrRootPath: root, keychainAccountKey: "fixture")
            XCTAssertThrowsError(try FileProviderConnectionDescriptor(remote: remote), "Accepted root \(root)")
        }
    }
}
