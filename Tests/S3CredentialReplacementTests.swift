import XCTest
@testable import FreeMount

final class S3CredentialReplacementTests: XCTestCase {
    func testRejectedVerificationDoesNotReplaceCredential() async throws {
        let recorder = ReplacementRecorder()
        let configuration = S3Configuration(provider: .other, endpoint: "https://example.com", region: "")
        do {
            try await S3CredentialReplacement.replace(configuration: configuration, bucket: "test-bucket", remoteName: "Test", accessKey: "new-key", secretKey: "new-secret", sessionToken: "new-token", verify: { _ in .failure("Denied") }, publish: { _ in await recorder.mark() })
            XCTFail("Verification should fail")
        } catch { }
        let published = await recorder.published
        XCTAssertFalse(published)
    }

    func testVerifiedReplacementIncludesToken() async throws {
        let recorder = ReplacementRecorder()
        let configuration = S3Configuration(provider: .other, endpoint: "https://example.com", region: "")
        try await S3CredentialReplacement.replace(configuration: configuration, bucket: "test-bucket", remoteName: "Test", accessKey: "new-key", secretKey: "new-secret", sessionToken: "new-token", verify: { options in
            XCTAssertEqual(options["_root"], "test-bucket")
            return .success("OK")
        }, publish: { credential in await recorder.set(credential) })
        let credential = await recorder.credential
        XCTAssertEqual(credential?.backendOptions["session_token"], "new-token")
        XCTAssertNil(credential?.backendOptions["_root"])
    }
}

private actor ReplacementRecorder {
    private(set) var published = false
    private(set) var credential: RcloneRemoteCredential?
    func mark() { published = true }
    func set(_ value: RcloneRemoteCredential) { published = true; credential = value }
}
