import Foundation
import Darwin

/// The unlinked stdin file contains only a verifier of the random RC password.
struct RcloneDaemonLaunch {
    static func arguments(port: Int) -> [String] {
        ["rcd", "--rc-addr=127.0.0.1:\(port)", "--config=/dev/null", "--rc-htpasswd=/dev/stdin", "--log-format=json", "--log-level=NOTICE"]
    }
    static func environment(inherited: [String: String]? = nil) -> [String: String] {
        let isExplicit = inherited != nil
        var env = (inherited ?? ProcessInfo.processInfo.environment).filter { !$0.key.uppercased().hasPrefix("RCLONE_") }
        if !isExplicit, let currentPath = env["PATH"] {
            let standardDirs = ["/opt/homebrew/bin", "/usr/local/bin"]
            let parts = currentPath.split(separator: ":").map(String.init)
            let missing = standardDirs.filter { !parts.contains($0) && FileManager.default.fileExists(atPath: $0) }
            if !missing.isEmpty {
                env["PATH"] = (parts + missing).joined(separator: ":")
            }
        }
        return env
    }
    static func authenticationInput(credentials: RcloneRPCredentials) throws -> FileHandle {
        var path = Array((NSTemporaryDirectory() + "freemount-rc-XXXXXX").utf8CString)
        let fd = mkstemp(&path)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard unlink(&path) == 0 else {
            let error = errno
            close(fd)
            throw POSIXError(POSIXErrorCode(rawValue: error) ?? .EIO)
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try file.write(contentsOf: credentials.htpasswdData)
            try file.seek(toOffset: 0)
            return file
        } catch {
            try? file.close()
            throw error
        }
    }
}

/// Do not forward the local Authorization header via redirects or cached login.
public final class RcloneTransportDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    public static func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: RcloneTransportDelegate(), delegateQueue: nil)
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    public func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        completionHandler(.performDefaultHandling, nil)
    }
}
