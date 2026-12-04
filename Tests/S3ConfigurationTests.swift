import XCTest
@testable import FreeMount

final class S3ConfigurationTests: XCTestCase {
    func testProviderOptionsAndTemporaryCredentials() throws {
        for (provider, expected) in [(S3Provider.aws, "AWS"), (.cloudflare, "Cloudflare"), (.minio, "Minio"), (.neon, "Neon"), (.other, "Other")] {
            let config = S3Configuration(provider: provider, endpoint: "https://storage.example:9443/api%20v1", region: "eu-west-1")
            let options = try config.backendOptions(accessKeyID: "access-fixture", secretAccessKey: "secret-fixture", sessionToken: "session-fixture")
            XCTAssertEqual(options["provider"], expected)
            XCTAssertEqual(options["endpoint"], "https://storage.example:9443/api%20v1")
            XCTAssertEqual(options["region"], "eu-west-1")
            XCTAssertEqual(options["access_key_id"], "access-fixture")
            XCTAssertEqual(options["secret_access_key"], "secret-fixture")
            XCTAssertEqual(options["session_token"], "session-fixture")
            XCTAssertEqual(options["env_auth"], "false")
            XCTAssertEqual(options["no_check_bucket"], "true")
        }
    }

    func testStaticCredentialsDoNotSendSessionToken() throws {
        let options = try S3Configuration(provider: .other, endpoint: "http://localhost:9000", region: "us-east-1")
            .backendOptions(accessKeyID: "access", secretAccessKey: "secret", sessionToken: "")
        XCTAssertNil(options["session_token"])
    }

    func testRejectsUnsafeOrInvalidEndpointsAndIncompleteCredentials() {
        for endpoint in ["", "ftp://example.com", "https://user:password@example.com", "https://example.com/?secret=value", "https://example.com/#part", "https://", "https://example.com/bad%zz"] {
            XCTAssertThrowsError(try S3Configuration(provider: .other, endpoint: endpoint, region: "")
                .backendOptions(accessKeyID: "access", secretAccessKey: "secret", sessionToken: ""), endpoint)
        }
        let config = S3Configuration(provider: .other, endpoint: "https://example.com", region: "")
        XCTAssertThrowsError(try config.backendOptions(accessKeyID: "", secretAccessKey: "secret", sessionToken: ""))
        XCTAssertThrowsError(try config.backendOptions(accessKeyID: "access", secretAccessKey: "", sessionToken: "token"))
    }

    func testBucketIsOneNonEmptyRootComponent() throws {
        XCTAssertEqual(try S3Configuration.bucketName("bucket.name-01"), "bucket.name-01")
        for bucket in ["", " ", ".", "..", "bucket/path", "bucket\\path", "bucket name"] {
            XCTAssertThrowsError(try S3Configuration.bucketName(bucket), bucket)
        }
    }

    func testNonSecretConfigurationRoundTripAndCredentialRedaction() throws {
        let config = S3Configuration(provider: .minio, endpoint: "https://storage.example/path%20one", region: "eu-west-1")
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(S3Configuration.self, from: data), config)
        let remote = RemoteConfig(name: "S3", provider: .s3, bucketOrRootPath: "bucket", keychainAccountKey: "credential.fixture", s3Configuration: config)
        XCTAssertEqual(try JSONDecoder().decode(RemoteConfig.self, from: JSONEncoder().encode(remote)), remote)
        let credential = RcloneRemoteCredential(remoteName: "S3", provider: .s3, backendOptions: try config.backendOptions(accessKeyID: "key", secretAccessKey: "secret", sessionToken: "session"))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("session"))
        XCTAssertEqual(try JSONDecoder().decode(RcloneRemoteCredential.self, from: JSONEncoder().encode(credential)), credential)
        for field in ["secret_access_key", "session_token", "access_key_id"] {
            let result = CredentialRedactor.redact("\(field)=sensitive-fixture")
            XCTAssertFalse(result.contains("sensitive-fixture"), field)
        }
    }
}
