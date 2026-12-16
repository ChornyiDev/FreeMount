import Foundation
import CryptoKit
import UniformTypeIdentifiers

/// One immutable bucket per backend. Object paths never select another bucket.
public actor GoogleCloudStorageFileProviderBackend: FileProviderPathPrimitives {
    private let connection: FileProviderConnectionDescriptor
    private let keychain: KeychainService
    private let injectedClient: RcloneClient?
    private let injectedStagingContainer: URL?
    private let injectedCredential: RcloneRemoteCredential?
    private let genericBackend: GenericRcloneFileProviderBackend

    public init(connection: FileProviderConnectionDescriptor, keychain: KeychainService = KeychainService(), client: RcloneClient? = nil, credential: RcloneRemoteCredential? = nil, stagingContainer: URL? = nil) throws {
        guard connection.provider == .googleCloudStorage || connection.provider == .s3 else { throw FileProviderDomainError.unsupportedProvider(connection.provider) }
        if connection.provider == .googleCloudStorage { try GoogleCloudStorageSelection.validateBucket(connection.rootPath) }
        else {
            guard !connection.rootPath.isEmpty, !connection.rootPath.contains("/"), connection.rootPath != ".", connection.rootPath != ".." else {
                throw FreeMountError.invalidConfiguration(reason: "An S3 connection requires one bucket.")
            }
        }
        self.connection = connection
        self.keychain = keychain
        self.injectedClient = client
        self.injectedCredential = credential
        self.injectedStagingContainer = stagingContainer

        let accountKey = connection.keychainAccountKey
        let rootPath = connection.rootPath
        let provider = connection.provider
        let options = Self.storageOptions(for: provider)
        self.genericBackend = GenericRcloneFileProviderBackend(
            fsProvider: {
                let resolved: RcloneRemoteCredential
                if let credential { resolved = credential }
                else { resolved = try await keychain.loadCredential(account: accountKey) }
                guard resolved.provider == provider,
                      resolved.backendOptions["type"] == provider.rawValue else {
                    throw FreeMountError.invalidConfiguration(reason: "The linked credential does not match this storage connection.")
                }
                return resolved.fileSystemReference(root: rootPath, additionalOptions: options)
            },
            isReadOnly: connection.isReadOnly,
            client: client,
            stagingContainer: stagingContainer
        )
    }

    func fileSystemReference(root: String? = nil) async throws -> RcloneFileSystemReference {
        let credential: RcloneRemoteCredential
        if let injectedCredential { credential = injectedCredential }
        else { credential = try await keychain.loadCredential(account: connection.keychainAccountKey) }
        guard credential.provider == connection.provider,
              credential.backendOptions["type"] == connection.provider.rawValue else {
            throw FreeMountError.invalidConfiguration(reason: "The linked credential does not match this storage connection.")
        }
        return credential.fileSystemReference(root: root ?? connection.rootPath, additionalOptions: Self.storageOptions(for: connection.provider))
    }

    private static func storageOptions(for provider: ProviderID) -> [String: String] {
        if provider == .s3 {
            return ["directory_markers": "true", "no_check_bucket": "true", "acl": ""]
        }
        return ["directory_markers": "true", "decompress": "false", "no_check_bucket": "true", "bucket_policy_only": "true", "bucket_acl": "", "object_acl": ""]
    }

    public func replaceAndMove(stagedFile: URL, from sourcePath: String, to destinationPath: String, condition: FileProviderMutationCondition) async throws -> FileProviderRemoteItem {
        if connection.provider == .s3 {
            let sourcePath = try writablePath(sourcePath)
            let destinationPath = try writablePath(destinationPath)
            guard let source = try await stat(at: sourcePath), !source.isDirectory else { throw FileProviderMutationError.versionConflict }
            try source.check(condition)
            guard try await stat(at: destinationPath) == nil else { throw FileProviderMutationError.versionConflict }
            let hashes = try Self.fileHashes(stagedFile)
            return try await Self.withS3PartialResult {
                try await upload(stagedFile: stagedFile, to: destinationPath)
                try Task.checkCancellation()
                guard try Self.fileHashes(stagedFile) == hashes,
                      let copied = try await client().stat(fs: fileSystemReference(), path: destinationPath, showHash: true),
                      !copied.isDir, let copiedHashes = copied.hashes, Self.hasMatchingChecksum(hashes, copiedHashes),
                      try await stat(at: sourcePath) == source else { throw GoogleCloudStorageError.sourceChanged }
                let result = try item(copied, fallbackPath: destinationPath)
                guard Array(result.path.utf8) == Array(destinationPath.utf8) else { throw GoogleCloudStorageError.sourceChanged }
                try Task.checkCancellation()
                try await deleteFile(at: sourcePath)
                return result
            }
        }
        guard let source = try await stat(at: sourcePath) else { throw FileProviderMutationError.versionConflict }
        try source.check(condition)
        let result = try await upload(stagedFile: stagedFile, to: destinationPath, condition: .absent)
        try await deleteItem(at: sourcePath, condition: condition, recursive: false)
        return result
    }

    private func client() async throws -> RcloneClient {
        if let injectedClient { return injectedClient }
        return try await RcloneClient.readyClient()
    }

    public func listChildren(at path: String) async throws -> [FileProviderRemoteItem] {
        let result = try await listing(at: path)
        return result.items
    }

    private func listing(at path: String) async throws -> (items: [FileProviderRemoteItem], omitted: Int) {
        let path = try normalizedStoragePath(path)
        try await ensureUnambiguous(path)
        let raw = try await client().list(fs: fileSystemReference(), path: path)
        let result = GoogleCloudPathPolicy.partition(raw, parent: path)
        let items = try result.supported.map { try item($0, fallbackPath: path) }
        return (items, result.omitted)
    }

    /// A stale Finder item or a newly created name must not select one of several
    /// remote entries that share a Finder name (file/prefix, case or Unicode).
    private func ensureUnambiguous(_ path: String) async throws {
        guard !path.isEmpty else { return }
        var parent = ""
        for component in path.split(separator: "/") {
            let target = parent.isEmpty ? String(component) : parent + "/" + component
            let raw: [RcloneListedItem]
            do { raw = try await client().list(fs: fileSystemReference(), path: parent) }
            catch let FreeMountError.rcloneError(code, message) where code == 404 || message.lowercased().contains("directory not found") {
                return // Missing parents may be created by an upload/mkdir.
            }
            let matches = raw.filter { GoogleCloudPathPolicy.finderKey($0.path) == GoogleCloudPathPolicy.finderKey(target) }
            guard matches.count <= 1, matches.first.map({ Array($0.path.utf8) == Array(target.utf8) }) ?? true else {
                throw objectNameError("The requested name is ambiguous or differs from the exact remote name.")
            }
            parent = target
        }
    }

    public func stat(at path: String) async throws -> FileProviderRemoteItem? {
        let path = try normalizedStoragePath(path)
        guard !path.isEmpty else { return nil }
        try await ensureUnambiguous(path)
        do {
            guard let value = try await client().stat(fs: fileSystemReference(), path: path) else { return nil }
            let mapped = try item(value, fallbackPath: path)
            guard Array(mapped.path.utf8) == Array(path.utf8) else { throw objectNameError("Metadata returned a different object path.") }
            return mapped
        } catch let FreeMountError.rcloneError(code, message) where code == 404 || message.lowercased().contains("object not found") || message.lowercased().contains("directory not found") {
            return nil
        }
    }

    private func item(_ value: RcloneListedItem, fallbackPath: String) throws -> FileProviderRemoteItem {
        let path = try normalizedStoragePath(value.path.isEmpty ? fallbackPath : value.path)
        return FileProviderRemoteItem(id: "path:\(path)", parentPath: FileProviderPath.parent(of: path), path: path, filename: path.split(separator: "/").last.map(String.init) ?? value.name, contentSize: max(0, value.size), contentType: value.mimeType, modifiedAt: value.isDir ? nil : value.modTime, isDirectory: value.isDir, remoteObjectID: value.id, isReadOnly: connection.isReadOnly)
    }

    func download(path: String, to stagingDirectory: URL) async throws -> URL {
        let path = try normalizedStoragePath(path, allowRoot: false)
        try await ensureUnambiguous(path)
        return try await genericBackend.download(path: path, to: stagingDirectory)
    }

    func upload(stagedFile: URL, to path: String) async throws {
        let path = try writablePath(path)
        try await ensureUnambiguous(path)
        try await genericBackend.upload(stagedFile: stagedFile, to: path)
    }

    func createDirectory(at path: String) async throws {
        let path = try writablePath(path)
        try await ensureUnambiguous(path)
        try await genericBackend.createDirectory(at: path)
    }

    func deleteFile(at path: String) async throws {
        let path = try writablePath(path)
        try await ensureUnambiguous(path)
        try await genericBackend.deleteFile(at: path)
    }

    func deleteDirectory(at path: String, recursive: Bool) async throws {
        let path = try writablePath(path)
        let snapshot = try await directorySnapshot(at: path)
        guard recursive || snapshot.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        for item in snapshot where !item.isDirectory {
            try Task.checkCancellation()
            guard try await stat(at: item.path) == item else { throw FileProviderMutationError.versionConflict }
            try await deleteFile(at: item.path)
        }
        for item in snapshot.filter(\.isDirectory).sorted(by: { $0.path.count > $1.path.count }) {
            try await removeEmptyDirectory(at: item.path)
        }
        try await removeEmptyDirectory(at: path)
    }

    private func removeEmptyDirectory(at path: String) async throws {
        let path = try writablePath(path)
        try await ensureUnambiguous(path)
        guard try await client().list(fs: fileSystemReference(), path: path).isEmpty else {
            throw objectNameError("The folder contains remaining objects.")
        }
        try await client().removeDirectory(fs: fileSystemReference(), path: path)
    }

    // Equivalent file names can be moved directly by ordinary GCS movefile.
    // Folder variants are declined before mutation rather than adding two-leg recovery.
    public func move(from sourcePath: String, to destinationPath: String, condition: FileProviderMutationCondition) async throws -> FileProviderRemoteItem {
        let source = try writablePath(sourcePath)
        let destination = try writablePath(destinationPath)
        guard let current = try await stat(at: source) else { throw FileProviderMutationError.versionConflict }
        try current.check(condition)
        if Array(source.utf8) == Array(destination.utf8) { return current }
        guard !destination.hasPrefix(source + "/") else { throw FileProviderPathError.traversalAttempt(destination) }
        let equivalent = GoogleCloudPathPolicy.finderKey(source) == GoogleCloudPathPolicy.finderKey(destination)
        if equivalent && current.isDirectory {
            throw objectNameError("Case/Unicode-equivalent folder renames are unavailable. Rename to a distinct name first.")
        }
        if !equivalent { try await ensureUnambiguous(destination) }
        guard try await rawStat(at: destination) == nil else { throw FileProviderMutationError.versionConflict }
        let verified = try await performMove(from: source, to: destination, expected: connection.provider == .s3 ? current : nil)
        if let verified { return verified }
        let observed = try await Task.detached { try await self.stat(at: destination) }.value
        guard let observed else { throw FileProviderMutationError.versionConflict }
        return observed
    }

    func move(from sourcePath: String, to destinationPath: String) async throws {
        _ = try await performMove(from: sourcePath, to: destinationPath, expected: nil)
    }

    private func performMove(from sourcePath: String, to destinationPath: String, expected: FileProviderRemoteItem?) async throws -> FileProviderRemoteItem? {
        let source = try writablePath(sourcePath)
        let destination = try writablePath(destinationPath)
        guard let current = try await stat(at: source) else { throw CocoaError(.fileNoSuchFile) }
        if let expected, expected != current { throw FileProviderMutationError.versionConflict }
        guard try await rawStat(at: destination) == nil else { throw CocoaError(.fileWriteFileExists) }
        if connection.provider == .s3 {
            if current.isDirectory { return try await moveS3Directory(from: source, to: destination) }
            return try await moveS3File(from: source, to: destination, current: current)
        }
        if current.isDirectory {
            let snapshot = try await directorySnapshot(at: source)
            let rc = try await client()
            try await rc.makeDirectory(fs: fileSystemReference(), path: destination)
            try await rc.copyDirectory(sourceFS: fileSystemReference(root: connection.rootPath + "/" + source),
                destinationFS: fileSystemReference(root: connection.rootPath + "/" + destination))
            // No source cleanup after a failed/unknown copy. Successful copies
            // are observed before source removal; metadata checks are not atomic.
            try Task.checkCancellation()
            let copied = try await directorySnapshot(at: destination)
            guard let destinationRoot = try await stat(at: destination), destinationRoot.isDirectory else { throw GoogleCloudStorageError.sourceChanged }
            let expected = snapshot.map { String($0.path.dropFirst(source.count)) + ":\($0.isDirectory):\($0.contentSize)" }.sorted()
            let actual = copied.map { String($0.path.dropFirst(destination.count)) + ":\($0.isDirectory):\($0.contentSize)" }.sorted()
            guard actual == expected, try await directorySnapshot(at: source) == snapshot else { throw GoogleCloudStorageError.sourceChanged }
            try Task.checkCancellation()
            try await deleteDirectory(at: source, recursive: true)
        } else {
            try await client().moveFile(sourceFS: fileSystemReference(), sourcePath: source,
                destinationFS: fileSystemReference(), destinationPath: destination)
        }
        return nil
    }

    private func moveS3File(from source: String, to destination: String, current: FileProviderRemoteItem) async throws -> FileProviderRemoteItem {
        let rc = try await client()
        let fs = try await fileSystemReference()
        guard let before = try await rc.stat(fs: fs, path: source, showHash: true), !before.isDir,
              let hashes = before.hashes, !Self.usableHashes(hashes).isEmpty else {
            throw FreeMountError.invalidConfiguration(reason: "The source has no checksum for safe move verification.")
        }
        return try await Self.withS3PartialResult {
            try await rc.copyFile(sourceFS: fs, sourcePath: source, destinationFS: fs, destinationPath: destination)
            try Task.checkCancellation()
            guard let copied = try await rc.stat(fs: fs, path: destination, showHash: true), !copied.isDir,
                  copied.size == before.size, let copiedHashes = copied.hashes,
                  Self.hasMatchingChecksum(hashes, copiedHashes),
                  let after = try await rc.stat(fs: fs, path: source, showHash: true),
                  after.size == before.size, after.modTime == before.modTime, after.hashes == before.hashes,
                  try await stat(at: source) == current else { throw GoogleCloudStorageError.sourceChanged }
            let verified = try item(copied, fallbackPath: destination)
            guard Array(verified.path.utf8) == Array(destination.utf8) else { throw GoogleCloudStorageError.sourceChanged }
            try Task.checkCancellation()
            try await deleteFile(at: source)
            return verified
        }
    }

    private static func withS3PartialResult<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        do { return try await operation() }
        catch is RcloneJobError { throw S3MoveError.unknownOutcome }
        catch { throw S3MoveError.partialCompletion }
    }

    private static func fileHashes(_ file: URL) throws -> [String: String] {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        var sha256 = SHA256()
        while true {
            try Task.checkCancellation()
            let data = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if data.isEmpty { break }
            md5.update(data: data)
            sha256.update(data: data)
        }
        return ["MD5": md5.finalize().map { String(format: "%02x", $0) }.joined(),
                "SHA-256": sha256.finalize().map { String(format: "%02x", $0) }.joined()]
    }

    private static func usableHashes(_ hashes: [String: String]) -> [String: String] {
        let lengths = ["md5": 32, "sha1": 40, "sha256": 64, "sha-256": 64]
        return hashes.filter { key, value in
            guard let length = lengths[key.lowercased()], value.utf8.count == length else { return false }
            return value.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
        }
    }

    private static func hasMatchingChecksum(_ lhs: [String: String], _ rhs: [String: String]) -> Bool {
        usableHashes(lhs).contains { key, value in
            usableHashes(rhs).contains { $0.key.lowercased().replacingOccurrences(of: "-", with: "") == key.lowercased().replacingOccurrences(of: "-", with: "") && $0.value.lowercased() == value.lowercased() }
        }
    }

    private func moveS3Directory(from source: String, to destination: String) async throws -> FileProviderRemoteItem {
        let snapshot = try await directorySnapshot(at: source)
        let rc = try await client()
        let fs = try await fileSystemReference()
        var before: [String: RcloneListedItem] = [:]
        for item in snapshot where !item.isDirectory {
            try Task.checkCancellation()
            guard let metadata = try await rc.stat(fs: fs, path: item.path, showHash: true), !metadata.isDir,
                  let hashes = metadata.hashes, !Self.usableHashes(hashes).isEmpty,
                  try await stat(at: item.path) == item else { throw GoogleCloudStorageError.sourceChanged }
            before[item.path] = metadata
        }
        try await rc.makeDirectory(fs: fs, path: destination)
        return try await Self.withS3PartialResult {
            try await rc.copyDirectory(sourceFS: fileSystemReference(root: connection.rootPath + "/" + source),
                                       destinationFS: fileSystemReference(root: connection.rootPath + "/" + destination))
            try Task.checkCancellation()
            let copied = try await directorySnapshot(at: destination)
            guard let root = try await stat(at: destination), root.isDirectory else { throw GoogleCloudStorageError.sourceChanged }
            let expected = snapshot.map { String($0.path.dropFirst(source.count)) + ":\($0.isDirectory):\($0.contentSize)" }.sorted()
            let actual = copied.map { String($0.path.dropFirst(destination.count)) + ":\($0.isDirectory):\($0.contentSize)" }.sorted()
            guard expected == actual, try await directorySnapshot(at: source) == snapshot else { throw GoogleCloudStorageError.sourceChanged }
            for item in snapshot where !item.isDirectory {
                try Task.checkCancellation()
                guard let original = before[item.path], let originalHashes = original.hashes,
                      let sourceNow = try await rc.stat(fs: fs, path: item.path, showHash: true),
                      sourceNow.size == original.size, sourceNow.modTime == original.modTime, sourceNow.hashes == original.hashes,
                      let target = try await rc.stat(fs: fs, path: destination + String(item.path.dropFirst(source.count)), showHash: true),
                      !target.isDir, target.size == original.size, let hashes = target.hashes,
                      Self.hasMatchingChecksum(originalHashes, hashes) else { throw GoogleCloudStorageError.sourceChanged }
            }
            try Task.checkCancellation()
            for item in snapshot where !item.isDirectory {
                try Task.checkCancellation()
                guard try await stat(at: item.path) == item else { throw FileProviderMutationError.versionConflict }
                try await deleteFile(at: item.path)
            }
            for item in snapshot.filter(\.isDirectory).sorted(by: { $0.path.count > $1.path.count }) {
                try Task.checkCancellation()
                try await removeEmptyDirectory(at: item.path)
            }
            try await removeEmptyDirectory(at: source)
            return root
        }
    }

    private func rawStat(at path: String) async throws -> FileProviderRemoteItem? {
        do {
            return try await client().stat(fs: fileSystemReference(), path: path).map { try item($0, fallbackPath: path) }
        } catch let FreeMountError.rcloneError(code, message) where code == 404 || message.lowercased().contains("object not found") || message.lowercased().contains("directory not found") {
            return nil
        }
    }

    private func directorySnapshot(at path: String) async throws -> [FileProviderRemoteItem] {
        try await FileProviderTreeReader.read(at: [path]) { folder in
            let result = try await self.listing(at: folder)
            guard result.omitted == 0 else { throw self.objectNameError("Folder operations cannot include hidden or ambiguous object names.") }
            return result.items
        }.sorted { $0.path < $1.path }
    }

    private func objectNameError(_ reason: String) -> any Error {
        connection.provider == .s3 ? S3ObjectNameError() : GoogleCloudStorageError.unsupportedObjectNames(reason)
    }

    private func normalizedStoragePath(_ path: String, allowRoot: Bool = true) throws -> String {
        do { return try Self.normalizedPath(path, allowRoot: allowRoot) }
        catch { throw objectNameError("The object path cannot be represented without changing its name.") }
    }

    static func normalizedPath(_ path: String, allowRoot: Bool = true) throws -> String {
        try GoogleCloudPathPolicy.validate(path, allowRoot: allowRoot)
    }

    private func writablePath(_ path: String) throws -> String {
        guard !connection.isReadOnly else { throw CocoaError(.fileWriteNoPermission) }
        let path = try normalizedStoragePath(path, allowRoot: false)
        return path
    }
}

public enum GoogleCloudStorageProvider {
    public static let registration = CloudProvider(
        id: .googleCloudStorage,
        displayName: "Google Cloud Storage",
        iconAssetName: "GoogleCloud",
        fallbackSystemIconName: "cloud.fill",
        accentColorHex: 0x4285F4,
        backendFactory: { try GoogleCloudStorageFileProviderBackend(connection: $0) },
        healthChecker: { remote in await GoogleCloudConnectionHealthChecker().check(remote) }
    )
}


/// S3 uses the same exact-name and complete-inventory object storage mechanics.
public typealias S3FileProviderBackend = GoogleCloudStorageFileProviderBackend

public enum S3MoveError: LocalizedError, Sendable, Equatable {
    case partialCompletion
    case unknownOutcome
    public var errorDescription: String? {
        switch self {
        case .partialCompletion: return "The move did not complete. Check the source and destination before retrying; some objects may have been copied or removed."
        case .unknownOutcome: return "The move outcome is unknown. Check the source and destination before retrying; remote changes may still be in progress."
        }
    }
}

public struct S3ConnectionHealthChecker: Sendable {
    public typealias Probe = @Sendable (RemoteConfig) async throws -> Void
    private let probe: Probe

    public init(probe: @escaping Probe = { remote in
        let descriptor = try FileProviderConnectionDescriptor(remote: remote)
        let backend = try S3FileProviderBackend(connection: descriptor)
        _ = try await backend.listChildren()
    }) { self.probe = probe }

    public func check(_ remote: RemoteConfig) async -> ConnectionHealth {
        do {
            try await probe(remote)
            return .healthy(checkedAt: Date())
        } catch is CancellationError {
            return .unknown
        } catch {
            return .unavailable(reason: "Could not access the S3 bucket. Check the connection, credentials, and bucket permissions.")
        }
    }
}

public enum S3ProviderRegistration {
    public static let registration = CloudProvider(
        id: .s3, displayName: "S3-compatible", iconAssetName: nil,
        fallbackSystemIconName: "externaldrive.connected.to.line.below", accentColorHex: 0xFF9900,
        backendFactory: { try S3FileProviderBackend(connection: $0) },
        healthChecker: { remote in await S3ConnectionHealthChecker().check(remote) }
    )
}

public struct S3ObjectNameError: LocalizedError, Sendable {
    public init() {}
    public var errorDescription: String? { "This object name cannot be safely represented in Finder. Inspect the objects in your storage service before retrying." }
}
