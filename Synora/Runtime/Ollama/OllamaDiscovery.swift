import Foundation

/// File-existence probe protocol enabling deterministic discovery unit tests.
public protocol ExecutableFileChecking: Sendable {
    func isExecutable(atPath path: String) -> Bool
    func environmentPATH() -> String
}

public struct SystemExecutableFileChecker: ExecutableFileChecking, Sendable {
    public init() {}

    public func isExecutable(atPath path: String) -> Bool {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: path)
    }

    public func environmentPATH() -> String {
        ProcessInfo.processInfo.environment["PATH"] ?? ""
    }
}

/// Discovers native macOS Ollama installations dynamically (Homebrew arm64, /usr/local, Ollama.app, PATH, custom).
public struct OllamaDiscovery: Sendable {
    public static let appleSiliconHomebrewPath = "/opt/homebrew/bin/ollama"
    public static let unixLocalPath = "/usr/local/bin/ollama"
    public static let macAppExecutablePath = "/Applications/Ollama.app/Contents/Resources/ollama"

    private let fileChecker: any ExecutableFileChecking

    public init(fileChecker: any ExecutableFileChecking = SystemExecutableFileChecker()) {
        self.fileChecker = fileChecker
    }

    public func discover(customPath: String? = nil) -> RuntimeInstallation? {
        if let custom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty,
           (try? InputValidator.validateExecutablePath(custom, checkFileSystem: false)) != nil,
           fileChecker.isExecutable(atPath: custom) {
            return RuntimeInstallation(executablePath: custom, source: .customConfigured)
        }

        let standardCandidates: [(String, RuntimeInstallSource)] = [
            (Self.appleSiliconHomebrewPath, .homebrewAppleSilicon),
            (Self.unixLocalPath, .homebrewIntelOrUnix),
            (Self.macAppExecutablePath, .officialMacApp)
        ]

        for (path, source) in standardCandidates where fileChecker.isExecutable(atPath: path) {
            return RuntimeInstallation(executablePath: path, source: source)
        }

        let pathDirs = fileChecker.environmentPATH().split(separator: ":").map(String.init)
        for dir in pathDirs where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent("ollama")
            if fileChecker.isExecutable(atPath: candidate) {
                return RuntimeInstallation(executablePath: candidate, source: .pathLookup)
            }
        }

        return nil
    }
}
