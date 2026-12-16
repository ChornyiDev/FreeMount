import Foundation

/// Names match providers supported by the pinned rclone runtime. Supabase uses Other.
public enum S3Provider: String, Codable, Sendable, CaseIterable {
    case aws = "AWS"
    case cloudflare = "Cloudflare"
    case minio = "Minio"
    case neon = "Neon"
    case other = "Other"

    public var displayName: String {
        switch self {
        case .aws: return "Amazon S3"
        case .cloudflare: return "Cloudflare R2"
        case .minio: return "MinIO"
        case .neon: return "Neon"
        case .other: return "Other / S3-compatible"
        }
    }
}

/// Non-secret connection parameters; credentials are stored in Keychain.
public struct S3Configuration: Codable, Sendable, Equatable {
    public var provider: S3Provider
    public var endpoint: String
    public var region: String

    public init(provider: S3Provider, endpoint: String, region: String) {
        self.provider = provider
        self.endpoint = endpoint
        self.region = region
    }

    public var usesUnencryptedHTTP: Bool {
        endpoint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasPrefix("http://")
    }

    public func backendOptions(accessKeyID: String, secretAccessKey: String, sessionToken: String = "") throws -> [String: String] {
        let endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        // URLComponents may silently repair invalid escapes, changing endpoint semantics.
        let bytes = Array(endpoint.utf8)
        for index in bytes.indices where bytes[index] == 37 {
            guard index + 2 < bytes.count, Self.isHex(bytes[index + 1]), Self.isHex(bytes[index + 2]) else {
                throw S3ConfigurationError.invalidEndpoint
            }
        }
        guard endpoint.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URLComponents(string: endpoint),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              url.port.map({ (1...65535).contains($0) }) ?? true else {
            throw S3ConfigurationError.invalidEndpoint
        }
        guard !accessKeyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !secretAccessKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw S3ConfigurationError.missingCredentials
        }
        var options = ["type": "s3", "provider": provider.rawValue, "endpoint": endpoint,
                       "region": region.trimmingCharacters(in: .whitespacesAndNewlines),
                       "env_auth": "false", "no_check_bucket": "true", "directory_markers": "true",
                       "access_key_id": accessKeyID, "secret_access_key": secretAccessKey]
        if !sessionToken.isEmpty { options["session_token"] = sessionToken }
        return options
    }

    public static func bucketName(_ value: String) throws -> String {
        let bucket = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bucket.isEmpty, bucket != ".", bucket != "..",
              !bucket.contains("/"), !bucket.contains("\\"),
              bucket.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil else {
            throw S3ConfigurationError.invalidBucket
        }
        return bucket
    }

    private static func isHex(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
    }
}

public enum S3ConfigurationError: LocalizedError, Sendable, Equatable {
    case invalidEndpoint, invalidBucket, missingCredentials

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint: return "Enter an HTTP or HTTPS endpoint without credentials, query, or fragment."
        case .invalidBucket: return "Enter a bucket name without a path or whitespace."
        case .missingCredentials: return "Enter an access key ID and secret access key."
        }
    }
}
