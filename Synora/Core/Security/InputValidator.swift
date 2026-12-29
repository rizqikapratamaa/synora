import Foundation

public enum ValidationError: LocalizedError, Equatable, Sendable {
    case invalidExecutablePath(String)
    case invalidModelName(String)
    case invalidPort(Int)
    case invalidHost(String)
    case invalidEndpointURL(String)

    public var errorDescription: String? {
        switch self {
        case .invalidExecutablePath(let reason): "Invalid executable path: \(reason)"
        case .invalidModelName(let reason): "Invalid model name: \(reason)"
        case .invalidPort(let port): "Invalid port \(port). Must be between 1024 and 65535."
        case .invalidHost(let host): "Invalid runtime host '\(host)'. Loopback (127.0.0.1 / localhost / ::1) is required by default."
        case .invalidEndpointURL(let reason): "Invalid endpoint URL: \(reason)"
        }
    }
}

/// Centralized input validation protecting process execution, networking, and runtime configuration (Section 31).
public enum InputValidator {
    public static let loopbackHosts: Set<String> = ["127.0.0.1", "localhost", "::1"]

    /// Validates an Ollama or custom model name/tag (no shell metacharacters, path traversal, or control chars).
    public static func validateModelName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 200 else {
            throw ValidationError.invalidModelName("Model name must be 1–200 characters.")
        }
        guard !trimmed.contains(".."), !trimmed.hasPrefix("-"), !trimmed.hasPrefix("/") else {
            throw ValidationError.invalidModelName("Model name contains disallowed prefix or traversal.")
        }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._:/-")
        guard trimmed.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            throw ValidationError.invalidModelName("Model name contains unsupported characters.")
        }
        return trimmed
    }

    /// Validates a user-configured executable path without executing shell commands.
    public static func validateExecutablePath(_ path: String, checkFileSystem: Bool = true) throws -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else {
            throw ValidationError.invalidExecutablePath("Path must be absolute.")
        }
        guard !trimmed.contains("\0"), !trimmed.contains("\n"), !trimmed.contains("..") else {
            throw ValidationError.invalidExecutablePath("Path contains disallowed characters or traversal.")
        }
        if checkFileSystem {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: trimmed, isDirectory: &isDir), !isDir.boolValue else {
                throw ValidationError.invalidExecutablePath("File does not exist or is a directory.")
            }
            guard FileManager.default.isExecutableFile(atPath: trimmed) else {
                throw ValidationError.invalidExecutablePath("File is not executable.")
            }
        }
        return trimmed
    }

    public static func validatePort(_ port: Int) throws -> Int {
        guard (1024...65535).contains(port) else {
            throw ValidationError.invalidPort(port)
        }
        return port
    }

    public static func validateRuntimeHost(_ host: String, allowNonLoopback: Bool = false) throws -> String {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else {
            throw ValidationError.invalidHost(host)
        }
        if !allowNonLoopback && !loopbackHosts.contains(trimmed) {
            throw ValidationError.invalidHost(host)
        }
        return trimmed
    }

    /// Validates cloud and local endpoint URLs. Requires HTTPS for all non-loopback hosts.
    public static func validateEndpointURL(_ urlString: String, allowLoopbackHTTP: Bool = true) throws -> URL {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty,
              let url = components.url else {
            throw ValidationError.invalidEndpointURL("Malformed URL.")
        }

        guard components.user == nil && components.password == nil else {
            throw ValidationError.invalidEndpointURL("Embedded URL credentials are not permitted.")
        }

        if scheme == "https" {
            return url
        }
        if scheme == "http" && allowLoopbackHTTP && loopbackHosts.contains(host) {
            return url
        }
        throw ValidationError.invalidEndpointURL("HTTPS is required for all non-loopback endpoints.")
    }
}
