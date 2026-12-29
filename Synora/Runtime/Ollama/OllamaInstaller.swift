import Foundation

public enum OllamaInstallerError: LocalizedError, Equatable, Sendable {
    case homebrewNotFound
    case externalRuntimeRunning
    case notInstalled
    case nonHomebrewInstallation(source: RuntimeInstallSource, path: String?)
    case commandFailed(exitCode: Int32, detail: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .homebrewNotFound:
            "Homebrew was not found on this Mac. Install Homebrew or download Ollama.app directly from https://ollama.com/download."
        case .externalRuntimeRunning:
            "An externally managed Ollama server is currently running. Stop it first (via Ollama.app, `brew services stop ollama`, or its terminal) before uninstalling."
        case .notInstalled:
            "Ollama is not currently installed."
        case .nonHomebrewInstallation(let source, let path):
            if let path {
                "Ollama was installed via \(source.label) (\(path)), not Homebrew. Remove it using its original installer or Finder."
            } else {
                "Ollama was installed via \(source.label), not Homebrew. Remove it using its original installer."
            }
        case .commandFailed(let code, let detail):
            detail.isEmpty ? "Homebrew command exited with status \(code)." : "Homebrew failed (exit \(code)): \(detail)"
        case .cancelled:
            "Operation was cancelled."
        }
    }
}

/// Manages explicit user-authorized native Ollama installation and uninstallation via Homebrew
/// using structured `Process.arguments` arrays (never shell interpolation).
public actor OllamaInstaller {
    public static let appleSiliconBrewPath = "/opt/homebrew/bin/brew"
    public static let intelBrewPath = "/usr/local/bin/brew"
    public static let officialDownloadURL = URL(string: "https://ollama.com/download")!

    private let fileChecker: any ExecutableFileChecking
    private let processLauncher: any ProcessLauncher
    private let logger: LogStore
    private let processRegistry: ManagedProcessRegistry?
    private var activeProcess: (any ManagedProcessHandle)?
    private var activeRecordID: UUID?

    public init(
        fileChecker: any ExecutableFileChecking = SystemExecutableFileChecker(),
        processLauncher: any ProcessLauncher = FoundationProcessLauncher(),
        logger: LogStore,
        processRegistry: ManagedProcessRegistry? = nil
    ) {
        self.fileChecker = fileChecker
        self.processLauncher = processLauncher
        self.logger = logger
        self.processRegistry = processRegistry
    }

    /// Dynamically discovers Homebrew on Apple Silicon or Intel macOS.
    public nonisolated func discoverHomebrewPath() -> String? {
        for candidate in [Self.appleSiliconBrewPath, Self.intelBrewPath] {
            if fileChecker.isExecutable(atPath: candidate) {
                return candidate
            }
        }
        let pathDirs = fileChecker.environmentPATH().split(separator: ":").map(String.init)
        for dir in pathDirs where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent("brew")
            if fileChecker.isExecutable(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    public func cancelActiveOperation() async {
        if let recID = activeRecordID, let registry = processRegistry {
            _ = await registry.terminateProcess(recordID: recID, gracefulTimeoutSeconds: 2.0, escalationTimeoutSeconds: 1.0)
            activeRecordID = nil
        }
        activeProcess?.terminate()
        activeProcess = nil
    }

    /// Installs native Ollama via `brew install ollama` after explicit user confirmation.
    public func installViaHomebrew(
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        guard let brewPath = discoverHomebrewPath() else {
            throw OllamaInstallerError.homebrewNotFound
        }
        await logger.log(.info, category: .runtime, "Starting user-authorized Ollama installation via \(brewPath) install ollama")
        try await runBrewCommand(brewPath: brewPath, arguments: ["install", "ollama"], onOutput: onOutput)
        await logger.log(.info, category: .runtime, "Completed Homebrew installation of Ollama.")
    }

    /// Uninstalls Homebrew-managed Ollama via `brew uninstall ollama`.
    /// Refuses to silently uninstall non-Homebrew installations or externally running servers.
    public func uninstallViaHomebrew(
        installation: RuntimeInstallation?,
        ownership: RuntimeOwnership,
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        if ownership == .externalAttachOnly {
            throw OllamaInstallerError.externalRuntimeRunning
        }
        guard let installation else {
            throw OllamaInstallerError.notInstalled
        }
        guard installation.source == .homebrewAppleSilicon || installation.source == .homebrewIntelOrUnix else {
            throw OllamaInstallerError.nonHomebrewInstallation(source: installation.source, path: installation.executablePath)
        }
        guard let brewPath = discoverHomebrewPath() else {
            throw OllamaInstallerError.homebrewNotFound
        }

        await logger.log(.info, category: .runtime, "Starting user-authorized Ollama uninstallation via \(brewPath) uninstall ollama")
        try await runBrewCommand(brewPath: brewPath, arguments: ["uninstall", "ollama"], onOutput: onOutput)
        await logger.log(.info, category: .runtime, "Completed Homebrew uninstallation of Ollama.")
    }

    private func runBrewCommand(
        brewPath: String,
        arguments: [String],
        onOutput: @escaping @Sendable (String) -> Void
    ) async throws {
        let logStore = self.logger
        let lastLines = OutputTailBox()

        let exitCode: Int32 = try await withCheckedThrowingContinuation { continuation in
            do {
                let handle = try processLauncher.launch(
                    executablePath: brewPath,
                    arguments: arguments,
                    environment: ["HOMEBREW_NO_AUTO_UPDATE": "1"],
                    onOutput: { line in
                        lastLines.append(line)
                        onOutput(line)
                        Task { await logStore.log(.debug, category: .runtime, "[brew] \(line)") }
                    },
                    onTermination: { code in
                        continuation.resume(returning: code)
                    }
                )
                self.activeProcess = handle
                let pid = handle.processIdentifier
                if let registry = self.processRegistry {
                    Task {
                        let rec = await registry.register(
                            resourceID: "installer-ollama-brew",
                            resourceType: .installerWorker,
                            providerID: ProviderID.ollama.rawValue,
                            runtimeID: "homebrew",
                            pid: pid,
                            executablePath: brewPath
                        )
                        self.setActiveRecordID(rec.id)
                    }
                }
            } catch {
                continuation.resume(throwing: OllamaInstallerError.commandFailed(exitCode: -1, detail: error.localizedDescription))
            }
        }

        if let recID = activeRecordID {
            await processRegistry?.unregister(recordID: recID)
            activeRecordID = nil
        }
        self.activeProcess = nil
        guard exitCode == 0 else {
            throw OllamaInstallerError.commandFailed(exitCode: exitCode, detail: lastLines.summary())
        }
    }

    private func setActiveRecordID(_ id: UUID?) {
        self.activeRecordID = id
    }
}

private final class OutputTailBox: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append(line)
        if lines.count > 8 {
            lines.removeFirst(lines.count - 8)
        }
    }

    func summary() -> String {
        lock.lock()
        defer { lock.unlock() }
        return lines.suffix(3).joined(separator: " | ")
    }
}
