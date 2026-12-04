import XCTest
@testable import FreeMount

final class CredentialRedactorS3Tests: XCTestCase {
    func testS3CredentialsAreRedactedInJSONAndConfigurationErrors() {
        let samples: [(String, [String])] = [
            (#"{"access_key_id":"AKIDSECRET","secret_access_key":"secretValue","session_token":"tokenValue"}"#, ["AKIDSECRET", "secretValue", "tokenValue"]),
            ("access_key_id=AKID123 secret_access_key=secret123 session_token=token123", ["AKID123", "secret123", "token123"]),
            ("X-Amz-Security-Token: headerToken", ["headerToken"]),
            (#"{"session_token":"sensitive\"with-escaped-quote"}"#, ["sensitive", "with-escaped-quote"]),
            ("AWS_ACCESS_KEY_ID=envKey AWS_SECRET_ACCESS_KEY=envSecret AWS_SESSION_TOKEN=envToken", ["envKey", "envSecret", "envToken"])
        ]
        for (input, secrets) in samples {
            let redacted = CredentialRedactor.redact(input)
            for secret in secrets { XCTAssertFalse(redacted.contains(secret), "Credential leaked: \(redacted)") }
            XCTAssertTrue(redacted.contains("<redacted>"))
        }
    }

    func testS3RedactionPreservesNonSecretDiagnosticContext() {
        let redacted = CredentialRedactor.redact("status=403 session_token=private-token endpoint=storage.example")
        XCTAssertTrue(redacted.contains("status=403"))
        XCTAssertTrue(redacted.contains("endpoint=storage.example"))
        XCTAssertFalse(redacted.contains("private-token"))
    }
}
