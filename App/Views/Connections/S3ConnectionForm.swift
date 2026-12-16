import SwiftUI

actor S3CredentialReplacementCoordinator {
    static let shared = S3CredentialReplacementCoordinator()
    private var revisions: [String: UUID] = [:]
    private var publications: [String: (id: UUID, task: Task<Void, Error>)] = [:]

    func begin(account: String) -> UUID {
        let revision = UUID()
        revisions[account] = revision
        return revision
    }

    func commit(account: String, revision: UUID, publish: @escaping @Sendable () async throws -> Void) async throws {
        guard revisions[account] == revision else { throw S3CredentialReplacementError.superseded }
        if let previous = publications[account] { _ = try? await previous.task.value }
        guard revisions[account] == revision else { throw S3CredentialReplacementError.superseded }
        let task = Task { try await publish() }
        let publicationID = UUID()
        publications[account] = (publicationID, task)
        do {
            try await task.value
            if publications[account]?.id == publicationID { publications[account] = nil }
            guard revisions[account] == revision else { throw S3CredentialReplacementError.superseded }
            revisions[account] = nil
        } catch {
            if publications[account]?.id == publicationID { publications[account] = nil }
            if revisions[account] == revision { revisions[account] = nil }
            throw error
        }
    }
}

struct S3ConnectionLifecycle {
    private(set) var isActive = true
    mutating func dismiss() { isActive = false }

    static func discardCredential(cleanup: () async throws -> Void, reportCleanupFailure: () async -> Void) async {
        do { try await cleanup() }
        catch { await reportCleanupFailure() }
    }
}

enum S3CredentialReplacement {
    static func replace(configuration: S3Configuration, bucket: String, remoteName: String,
                        accessKey: String, secretKey: String, sessionToken: String,
                        verify: @Sendable ([String: String]) async -> PreflightResult,
                        publish: @Sendable (RcloneRemoteCredential) async throws -> Void) async throws {
        let bucket = try S3Configuration.bucketName(bucket)
        let options = try configuration.backendOptions(accessKeyID: accessKey, secretAccessKey: secretKey, sessionToken: sessionToken)
        var rooted = options
        rooted["_root"] = bucket
        guard await verify(rooted).isSuccess else { throw S3CredentialReplacementError.verificationFailed }
        try await publish(RcloneRemoteCredential(remoteName: remoteName, provider: .s3, backendOptions: options))
    }
}

enum S3CredentialReplacementError: LocalizedError {
    case verificationFailed, superseded
    var errorDescription: String? {
        switch self {
        case .verificationFailed: return "Could not verify the bucket. Check the endpoint, region, credentials and bucket permissions."
        case .superseded: return "A newer credential replacement superseded this attempt."
        }
    }
}

/// Tracks the inputs associated with an asynchronous verification.
struct S3ConnectionVerification {
    private(set) var state: ConnectionVerificationState = .untested
    private var revision = UUID()
    var canSave: Bool { state.isVerified }

    mutating func invalidate() {
        revision = UUID()
        state = .untested
    }

    mutating func begin() -> UUID {
        revision = UUID()
        state = .testing
        return revision
    }

    mutating func finish(_ result: PreflightResult, revision: UUID) {
        guard self.revision == revision else { return }
        state = result.isSuccess ? .verified(message: result.message) : .failed(message: result.message)
    }
}

struct S3ConnectionForm: View {
    static func suggestedName(provider: S3Provider, current: String, isCustom: Bool, existingNames: [String]) -> String {
        guard !isCustom else { return current }
        let base = provider == .other ? "S3-compatible" : provider.displayName
        return AddConnectionView.uniqueName(base: base, existingNames: existingNames)
    }

    let keychain: KeychainService
    let supervisor: RcloneProcessSupervisor
    let existingNames: [String]
    let onSave: (RemoteConfig) -> Void
    let onCancel: () -> Void
    let onCredentialCleanupFailure: () -> Void
    @Binding var name: String
    @Binding var isCustomName: Bool
    @FocusState private var isNameFocused: Bool

    @State private var provider: S3Provider = .other
    @State private var endpoint = ""
    @State private var region = ""
    @State private var bucket = ""
    @State private var accessKey = ""
    @State private var secretKey = ""
    @State private var sessionToken = ""
    @State private var autoMount = false
    @State private var readOnly = false
    @State private var busy = false
    @State private var discovering = false
    @State private var discoveryRevision = UUID()
    @State private var buckets: [String] = []
    @State private var discoveryMessage: String?
    @State private var verification = S3ConnectionVerification()
    @State private var errorMessage: String?
    @State private var lifecycle = S3ConnectionLifecycle()

    private var configuration: S3Configuration { .init(provider: provider, endpoint: endpoint, region: region) }
    private var options: [String: String]? {
        try? configuration.backendOptions(accessKeyID: accessKey, secretAccessKey: secretKey, sessionToken: sessionToken)
    }
    private var bucketName: String? { try? S3Configuration.bucketName(bucket) }
    private var duplicateName: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return existingNames.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(trimmed) == .orderedSame }
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !duplicateName && options != nil && bucketName != nil && verification.canSave
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: DSSpacing.xl) {
                    ConnectionFormSection(title: "CONNECTION") {
                        TextField("Connection Name", text: $name).textFieldStyle(.roundedBorder)
                            .focused($isNameFocused)
                            .onChange(of: name) { _, _ in if isNameFocused { isCustomName = true } }
                        if duplicateName { Text("A connection with this name already exists.").font(.caption).foregroundStyle(Color.dsAmber) }
                    }
                    ConnectionFormSection(title: "1. S3 SERVICE") {
                        Picker("Provider", selection: $provider) {
                            ForEach(S3Provider.allCases, id: \.self) { Text($0.displayName).tag($0) }
                        }
                        Text("Provider selection does not imply that the service has been verified.")
                            .font(.caption).foregroundStyle(Color.dsTextMuted)
                        TextField("Endpoint URL", text: $endpoint).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        if configuration.usesUnencryptedHTTP {
                            Text("HTTP sends credentials and files without encryption.").font(.caption).foregroundStyle(Color.dsAmber)
                        }
                        TextField("Region (if required)", text: $region).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    }.disabled(busy)
                    ConnectionFormSection(title: "2. CREDENTIALS") {
                        TextField("Access Key ID", text: $accessKey).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        SecureField("Secret Access Key", text: $secretKey).textFieldStyle(.roundedBorder)
                        SecureField("Session Token (optional)", text: $sessionToken).textFieldStyle(.roundedBorder)
                        Text("Temporary credentials must be replaced when they expire.").font(.caption).foregroundStyle(Color.dsTextMuted)
                    }.disabled(busy)
                    ConnectionFormSection(title: "3. BUCKET") {
                        TextField("Bucket name", text: $bucket).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                        HStack {
                            Button(discovering ? "Discovering…" : "Discover Buckets", action: discoverBuckets)
                                .disabled(options == nil || discovering || busy)
                            if !buckets.isEmpty {
                                Menu("Choose Bucket") {
                                    ForEach(buckets, id: \.self) { value in Button(value) { bucket = value } }
                                }
                            }
                        }
                        Text("Bucket discovery is optional. Enter a bucket manually if account-wide listing is unavailable.")
                            .font(.caption).foregroundStyle(Color.dsTextMuted)
                        if let discoveryMessage { Text(discoveryMessage).font(.caption).foregroundStyle(Color.dsAmber) }
                    }.disabled(busy)
                    ConnectionTestSection(title: "4. TEST CONNECTION", verificationState: verification.state,
                        canTest: options != nil && bucketName != nil, busy: busy,
                        progressMessage: "Checking access to the selected bucket…", onTest: testConnection)
                    Text("The connection test checks listing access; it does not verify write permissions.")
                        .font(.caption).foregroundStyle(Color.dsTextMuted)
                    ConnectionFormSection(title: "5. OPTIONS") {
                        Toggle("Connect automatically on app launch", isOn: $autoMount)
                        Toggle("Mount read-only", isOn: $readOnly)
                    }.disabled(busy)
                    if let errorMessage { Text(errorMessage).font(.caption).foregroundStyle(Color.dsRed) }
                }.padding(DSSpacing.xl)
            }
            Divider().overlay(Color.dsBorderSubtle)
            ConnectionFormFooter(title: busy ? "Saving…" : "Save & Connect", busy: busy,
                enabled: !busy && canSave, onCancel: onCancel, onAction: save)
        }
        .onChange(of: provider) { _, selected in
            name = Self.suggestedName(provider: selected, current: name, isCustom: isCustomName, existingNames: existingNames)
            invalidateConfiguration()
        }
        .onChange(of: endpoint) { _, _ in invalidateConfiguration() }
        .onChange(of: region) { _, _ in invalidateConfiguration() }
        .onChange(of: accessKey) { _, _ in invalidateConfiguration() }
        .onChange(of: secretKey) { _, _ in invalidateConfiguration() }
        .onChange(of: sessionToken) { _, _ in invalidateConfiguration() }
        .onChange(of: bucket) { _, _ in verification.invalidate(); errorMessage = nil }
        .onDisappear { lifecycle.dismiss() }
    }

    private func invalidateConfiguration() {
        verification.invalidate()
        discoveryRevision = UUID()
        discovering = false
        buckets = []
        discoveryMessage = nil
        errorMessage = nil
    }

    private func discoverBuckets() {
        guard let options, !discovering, !busy else { return }
        let revision = UUID()
        discoveryRevision = revision
        discovering = true
        discoveryMessage = nil
        Task { @MainActor in
            do {
                let client = try await supervisor.startDaemon()
                var rootOptions = options
                rootOptions["_root"] = ""
                let items = try await client.list(fs: .configuration(rootOptions), path: "")
                guard discoveryRevision == revision else { return }
                buckets = items.filter(\.isDir).map(\.name).filter { (try? S3Configuration.bucketName($0)) != nil }.sorted()
                discoveryMessage = buckets.isEmpty ? "No buckets were returned. You can enter one manually." : nil
            } catch {
                guard discoveryRevision == revision else { return }
                buckets = []
                discoveryMessage = "Bucket discovery failed. Check the endpoint, credentials and permissions, or enter a bucket manually."
            }
            discovering = false
        }
    }

    private func testConnection() {
        guard var options, let bucketName, !busy, !verification.state.isTesting else { return }
        options["_root"] = bucketName
        let revision = verification.begin()
        Task { @MainActor in
            do {
                let client = try await supervisor.startDaemon()
                let result = await ConnectionPreflightService.shared.verify(client: client, backendOptions: options)
                let safeResult = result.isSuccess ? result : .failure("Could not verify this bucket. Check the endpoint, region, credentials and bucket permissions.")
                verification.finish(safeResult, revision: revision)
            } catch {
                verification.finish(.failure("Could not verify this bucket. Check the endpoint, region, credentials and bucket permissions."), revision: revision)
            }
        }
    }

    private func save() {
        guard canSave, !busy, let options, let bucketName else { return }
        let remoteName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedConfiguration = configuration
        let account = "s3.\(UUID().uuidString.lowercased())"
        let selectedAutoMount = autoMount
        let selectedReadOnly = readOnly
        busy = true
        errorMessage = nil
        Task { @MainActor in
            do {
                try await keychain.saveCredential(RcloneRemoteCredential(remoteName: remoteName, provider: .s3, backendOptions: options), account: account)
                guard lifecycle.isActive else {
                    await S3ConnectionLifecycle.discardCredential(cleanup: {
                        try await keychain.deleteCredential(account: account)
                    }, reportCleanupFailure: {
                        onCredentialCleanupFailure()
                    })
                    busy = false
                    return
                }
                let remote = RemoteConfig(name: remoteName, provider: .s3, bucketOrRootPath: bucketName,
                    keychainAccountKey: account, s3Configuration: selectedConfiguration,
                    autoMountAtLaunch: selectedAutoMount, isReadOnly: selectedReadOnly)
                busy = false
                onSave(remote)
            } catch {
                busy = false
                errorMessage = CredentialRedactor.redact(error.localizedDescription)
            }
        }
    }
}
