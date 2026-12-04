import XCTest
@testable import FreeMount

@MainActor
final class S3CredentialReconciliationTests: XCTestCase {
    private func record(_ account: String) -> KeychainCredentialRecord {
        KeychainCredentialRecord(account: account, credential: RcloneRemoteCredential(remoteName: "Bucket", provider: .s3, backendOptions: ["type": "s3", "secret_access_key": "fixture"]))
    }

    func testOrphanCredentialDoesNotCreateInvalidConnection() {
        let state = AppState(remoteStore: RemoteConfigStore(defaults: EphemeralUserDefaults()))
        state.restoreRemotesIfEmpty(from: [record("s3.orphan")])
        XCTAssertTrue(state.remotes.isEmpty)
    }

    func testOrphanCannotRebindExistingConnectionByName() {
        let config = S3Configuration(provider: .other, endpoint: "https://example.com", region: "us-east-1")
        let original = RemoteConfig(name: "Bucket", provider: .s3, bucketOrRootPath: "data", keychainAccountKey: "s3.current", s3Configuration: config)
        let state = AppState(remotes: [original], remoteStore: RemoteConfigStore(defaults: EphemeralUserDefaults()))
        state.reconcileRemotes(from: [record("s3.orphan")])
        XCTAssertEqual(state.remotes, [original])
    }

    func testMatchingCredentialPreservesExistingConnection() {
        let config = S3Configuration(provider: .other, endpoint: "https://example.com", region: "us-east-1")
        let original = RemoteConfig(name: "Bucket", provider: .s3, bucketOrRootPath: "data", keychainAccountKey: "s3.current", s3Configuration: config)
        let state = AppState(remotes: [original], remoteStore: RemoteConfigStore(defaults: EphemeralUserDefaults()))
        state.reconcileRemotes(from: [record("s3.current")])
        XCTAssertEqual(state.remotes, [original])
    }
}
