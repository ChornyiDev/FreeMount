import XCTest
import FileProvider
@testable import FreeMount

final class S3FileProviderBackendTests: XCTestCase {
    private let http = MockHTTPRouter()

    override func tearDown() { http.handler = nil }

    private func backend(readOnly: Bool = false, credentialProvider: ProviderID = .s3) throws -> S3FileProviderBackend {
        let json = """
        {"domain":{"remoteID":"00000000-0000-0000-0000-000000000001","displayName":"S3 fixture","provider":"s3"},"rootPath":"bucket","keychainAccountKey":"fixture","isReadOnly":\(readOnly)}
        """
        let descriptor = try JSONDecoder().decode(FileProviderConnectionDescriptor.self, from: Data(json.utf8))
        let credential = RcloneRemoteCredential(remoteName: "S3 fixture", provider: credentialProvider,
            backendOptions: ["type": "s3", "provider": "Other", "access_key_id": "fixture", "secret_access_key": "secret", "session_token": "token"])
        let configuration = URLSessionConfiguration.ephemeral
        http.configure(configuration)
        let client = RcloneClient(port: 5572, urlSession: URLSession(configuration: configuration), credentialProvider: testRPCCredentialProvider)
        return try S3FileProviderBackend(connection: descriptor, client: client, credential: credential, stagingContainer: FileManager.default.temporaryDirectory)
    }

    func testBucketRootAndSafeRuntimeOptions() async throws {
        let reference = try await backend().fileSystemReference()
        guard case .configuration(let options) = reference else { return XCTFail("Expected in-memory options") }
        XCTAssertEqual(options["_root"], "bucket")
        XCTAssertEqual(options["no_check_bucket"], "true")
        XCTAssertEqual(options["directory_markers"], "true")
        XCTAssertEqual(options["session_token"], "token")
    }

    func testWrongCredentialIsRejected() async throws {
        do { _ = try await backend(credentialProvider: .webdav).fileSystemReference(); XCTFail("Expected credential mismatch") }
        catch { XCTAssertTrue(error is FreeMountError) }
    }

    func testReadOnlyAndInvalidPathsNeverReachNetwork() async throws {
        http.handler = { _ in XCTFail("Unexpected network access"); throw URLError(.badURL) }
        let readOnly = try backend(readOnly: true)
        do { try await readOnly.createDirectory(at: "folder"); XCTFail("Expected read-only rejection") }
        catch { XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission) }
        let writable = try backend()
        for path in ["a//b", "a/./b", "../other", "/absolute"] {
            do { try await writable.deleteFile(at: path); XCTFail("Accepted invalid path: \(path)") }
            catch { }
        }
    }

    func testUnavailableFolderMoveNeverDeletesSource() async throws {
        let rc = MoveRC(); rc.seed(); rc.failOnce = "/operations/copyfile:source/a.txt"
        http.handler = rc.handle
        do { try await backend().move(from: "source", to: "target"); XCTFail("Expected copy failure") }
        catch { }
        XCTAssertNotNil(rc.items["source/a.txt"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testFolderMoveNeverDeletesSourceWithoutVerification() async throws {
        let rc = MoveRC(); rc.seed()
        http.handler = rc.handle
        do { try await backend().move(from: "source", to: "target"); XCTFail("Size alone must not authorize cleanup") }
        catch { }
        XCTAssertNotNil(rc.items["source/a.txt"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }
    func testFileMoveCopiesAndVerifiesMatchingHashesBeforeDeletingSource() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        try await backend().move(from: "source", to: "target")
        XCTAssertEqual(rc.copies["source"], 1)
        XCTAssertEqual(rc.deletes, ["source"])
        XCTAssertNotNil(rc.items["target"])
    }

    func testFileMoveWithMismatchedHashesRetainsSource() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": payload?["remote"] as? String == "source" ? "0123456789abcdef0123456789abcdef" : "1123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target"); XCTFail("Mismatched content must retain the source") }
        catch { }
        XCTAssertEqual(rc.copies["source"], 1)
        XCTAssertNotNil(rc.items["source"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testFolderMoveVerifiesEveryFileBeforeDeletingSource() async throws {
        let rc = MoveRC(); rc.seed()
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any], item["IsDir"] as? Bool == false {
                let path = payload?["remote"] as? String ?? ""
                item["Hashes"] = ["MD5": path.hasSuffix("a.txt") ? "0123456789abcdef0123456789abcdef" : "1123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        try await backend().move(from: "source", to: "target")
        XCTAssertNil(rc.items["source/a.txt"])
        XCTAssertNil(rc.items["source/b.txt"])
        XCTAssertNotNil(rc.items["target/a.txt"])
        XCTAssertNotNil(rc.items["target/b.txt"])
    }

    func testPartialFolderCopyFailurePreservesSource() async throws {
        let rc = MoveRC(); rc.seed(); rc.failOnce = "/operations/copyfile:source/b.txt"
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any], item["IsDir"] as? Bool == false {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target"); XCTFail("Expected partial copy failure") }
        catch { }
        XCTAssertNil(rc.failOnce)
        XCTAssertNotNil(rc.items["source/a.txt"])
        XCTAssertNotNil(rc.items["source/b.txt"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testNewObjectAppearingAfterVerificationIsNeverDeleted() async throws {
        let rc = MoveRC(); rc.seed()
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            if payload?["remote"] as? String == "target/b.txt" { rc.file("source/late.txt", size: 8) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any], item["IsDir"] as? Bool == false {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target") } catch { }
        XCTAssertNotNil(rc.items["source/late.txt"])
        XCTAssertFalse(rc.deletes.contains("source/late.txt"))
    }

    func testConditionedMoveRejectsSourceChangedAfterInitialCheck() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        var sourceStats = 0
        http.handler = { request in
            if request.url!.path == "/operations/stat" {
                let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
                if payload?["remote"] as? String == "source" {
                    sourceStats += 1
                    if sourceStats == 3 { rc.file("source", size: 11) }
                }
            }
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        let backend = try backend()
        let original = try await backend.stat(at: "source")!
        do { _ = try await backend.move(from: "source", to: "target", condition: .contentVersion(original.contentVersion)); XCTFail("Expected version conflict") }
        catch { }
        XCTAssertEqual(rc.items["source"]?.size, 11)
        XCTAssertTrue(rc.copies.isEmpty)
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testMoveReturnsVerifiedDestinationAfterDeleteWithoutAnotherStat() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            if request.url!.path == "/operations/stat", payload?["remote"] as? String == "target", !rc.deletes.isEmpty {
                throw URLError(.notConnectedToInternet)
            }
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat", let options = payload?["opt"] as? [String: Any], options["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        let backend = try backend()
        let original = try await backend.stat(at: "source")!
        let moved = try await backend.move(from: "source", to: "target", condition: .contentVersion(original.contentVersion))
        XCTAssertEqual(moved.path, "target")
        XCTAssertEqual(rc.deletes, ["source"])
    }

    func testReplaceAndMoveVerifiesUploadedContentBeforeSourceDeletion() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "5d41402abc4b2a76b9719d911017c592"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("hello".utf8).write(to: file)
        let backend = try backend()
        let original = try await backend.stat(at: "source")!
        let result = try await backend.replaceAndMove(stagedFile: file, from: "source", to: "target", condition: .contentVersion(original.contentVersion))
        XCTAssertEqual(result.path, "target")
        XCTAssertEqual(rc.items["target"]?.size, 5)
        XCTAssertEqual(rc.deletes, ["source"])
    }

    func testFileMoveWithoutChecksumDoesNotStartCopy() async throws {
        let rc = MoveRC(); rc.file("source", size: 10); http.handler = rc.handle
        do { try await backend().move(from: "source", to: "target"); XCTFail("Missing checksum must reject the move") } catch { }
        XCTAssertNotNil(rc.items["source"])
        XCTAssertTrue(rc.copies.isEmpty)
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testLostCopyResponsePreservesSourceEvenIfDestinationExists() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            if request.url!.path == "/operations/copyfile" { throw URLError(.timedOut) }
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target"); XCTFail("Expected uncertain copy") }
        catch { XCTAssertEqual(error as? S3MoveError, .unknownOutcome) }
        XCTAssertNotNil(rc.items["source"])
        XCTAssertNotNil(rc.items["target"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testReplaceAndMoveSupportsSHA256OnlyProviders() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["SHA256": "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("hello".utf8).write(to: file)
        let backend = try backend()
        let original = try await backend.stat(at: "source")!
        let result = try await backend.replaceAndMove(stagedFile: file, from: "source", to: "target", condition: .contentVersion(original.contentVersion))
        XCTAssertEqual(result.path, "target")
        XCTAssertEqual(rc.items["target"]?.size, 5)
        XCTAssertEqual(rc.deletes, ["source"])
    }


    func testFolderCleanupFailureReportsPartialCompletion() async throws {
        let rc = MoveRC(); rc.seed(); rc.failOnce = "/operations/deletefile:source/b.txt"
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any], item["IsDir"] as? Bool == false {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target"); XCTFail("Expected partial completion") }
        catch { XCTAssertEqual(error as? S3MoveError, .partialCompletion) }
        XCTAssertNil(rc.items["source/a.txt"])
        XCTAssertNotNil(rc.items["source/b.txt"])
        XCTAssertNotNil(rc.items["target/a.txt"])
    }

    func testPartialCompletionMapsToActionableFinderError() {
        let mapped = FreeMountFileProviderErrorMapping.map(S3MoveError.partialCompletion) as NSError
        XCTAssertEqual(mapped.domain, NSFileProviderErrorDomain)
        XCTAssertTrue(mapped.localizedDescription.contains("source and destination"))
    }

    func testCancellationAfterCopyReportsPartialCompletionAndPreservesSource() async throws {
        let rc = MoveRC(); rc.file("source", size: 10)
        http.handler = { request in
            let (response, data) = try rc.handle(request)
            guard request.url!.path == "/operations/stat" else { return (response, data) }
            let payload = try JSONSerialization.jsonObject(with: rc.body(request)) as? [String: Any]
            guard let opt = payload?["opt"] as? [String: Any], opt["showHash"] as? Bool == true else { return (response, data) }
            if payload?["remote"] as? String == "target" { throw CancellationError() }
            var body = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            if var item = body["item"] as? [String: Any] {
                item["Hashes"] = ["MD5": "0123456789abcdef0123456789abcdef"]
                body["item"] = item
            }
            return (response, try JSONSerialization.data(withJSONObject: body))
        }
        do { try await backend().move(from: "source", to: "target"); XCTFail("Expected partial completion") }
        catch { XCTAssertEqual(error as? S3MoveError, .partialCompletion) }
        XCTAssertNotNil(rc.items["source"])
        XCTAssertNotNil(rc.items["target"])
        XCTAssertTrue(rc.deletes.isEmpty)
    }

    func testUnknownMoveOutcomeMapsToReconciliationWithoutStagingClaim() {
        let mapped = FreeMountFileProviderErrorMapping.map(S3MoveError.unknownOutcome) as NSError
        XCTAssertEqual(mapped.domain, NSFileProviderErrorDomain)
        XCTAssertTrue(mapped.localizedDescription.contains("source and destination"))
        XCTAssertFalse(mapped.localizedDescription.contains("Staging was retained"))
    }

    func testInvalidS3ObjectNameUsesProviderNeutralFinderError() async throws {
        do { try await backend().deleteFile(at: "a//b"); XCTFail("Expected invalid name") }
        catch {
            let mapped = FreeMountFileProviderErrorMapping.map(error) as NSError
            XCTAssertTrue(mapped.localizedDescription.localizedCaseInsensitiveContains("object"))
            XCTAssertFalse(mapped.localizedDescription.localizedCaseInsensitiveContains("google"))
        }
    }

}
