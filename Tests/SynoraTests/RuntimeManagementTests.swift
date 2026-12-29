import Foundation
import Testing
@testable import SynoraCore

@Suite("Runtime Management")
struct RuntimeManagementTests {
    @Test("Discovers Apple Silicon Homebrew Ollama first")
    func discoveryOrder() {
        let checker = MockExecutableChecker(
            executables: ["/opt/homebrew/bin/ollama", "/usr/local/bin/ollama"],
            pathEnv: "/usr/bin:/usr/local/bin"
        )
        let discovery = OllamaDiscovery(fileChecker: checker)
        let found = discovery.discover()
        #expect(found?.executablePath == "/opt/homebrew/bin/ollama")
        #expect(found?.source == .homebrewAppleSilicon)
    }

    @Test("Discovers Ollama.app and custom executable paths")
    func discoveryAppAndCustom() {
        let appChecker = MockExecutableChecker(
            executables: ["/Applications/Ollama.app/Contents/Resources/ollama"]
        )
        let appFound = OllamaDiscovery(fileChecker: appChecker).discover()
        #expect(appFound?.source == .officialMacApp)

        let customChecker = MockExecutableChecker(executables: ["/Users/tester/bin/ollama"])
        let customFound = OllamaDiscovery(fileChecker: customChecker).discover(customPath: "/Users/tester/bin/ollama")
        #expect(customFound?.source == .customConfigured)
        #expect(customFound?.executablePath == "/Users/tester/bin/ollama")
    }

    @Test("Parses CLI version output reliably")
    func parseVersion() {
        #expect(OllamaRuntimeManager.parseCLIVersion("ollama version is 0.6.5") == "0.6.5")
        #expect(OllamaRuntimeManager.parseCLIVersion("v0.5.12") == "0.5.12")
    }

    @Test("Attaches in read-only mode to existing external Ollama and refuses to stop it")
    func externalAttachOnlyMode() async throws {
        let http = MockHTTPClient(dataHandler: { req in
            if req.url?.path == "/api/version" {
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.4"}"#.utf8))
            }
            return HTTPDataResponse(statusCode: 404, headers: [:], body: Data())
        })
        let launcher = MockProcessLauncher()
        let discovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"]))
        let manager = OllamaRuntimeManager(
            discovery: discovery,
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )

        let state = try await manager.start()
        #expect(state == .running(ownership: .externalAttachOnly, pid: nil, version: "0.6.4"))
        #expect(launcher.launchCount == 0)

        await #expect(throws: RuntimeManagerError.cannotStopExternalRuntime) {
            _ = try await manager.stop()
        }
    }

    @Test("Detects port conflict when non-Ollama service occupies port")
    func portConflictDetection() async {
        let http = MockHTTPClient(dataHandler: { _ in
            throw InferenceError.networkUnavailable(detail: "not ollama")
        })
        let launcher = MockProcessLauncher()
        launcher.portListening = true
        let discovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"]))
        let manager = OllamaRuntimeManager(
            discovery: discovery,
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )

        await #expect(throws: RuntimeManagerError.portConflict(host: "127.0.0.1", port: 11434)) {
            _ = try await manager.start()
        }
        #expect(launcher.launchCount == 0)
    }

    @Test("Starts, prevents duplicate start, applies env vars, and stops managed runtime safely")
    func managedLifecycleAndDuplicatePrevention() async throws {
        final class ServerFlag: @unchecked Sendable { var running = false }
        let flag = ServerFlag()

        let http = MockHTTPClient(dataHandler: { req in
            if req.url?.path == "/api/version", flag.running {
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8))
            }
            throw InferenceError.networkUnavailable(detail: "offline")
        })

        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = { flag.running = true }

        let config = OllamaRuntimeConfig(
            host: "127.0.0.1",
            port: 11434,
            maxLoadedModels: 1,
            numParallel: 1,
            defaultContextLength: 4096,
            defaultKeepAlive: "60s"
        )
        let discovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"]))
        let manager = OllamaRuntimeManager(
            config: config,
            discovery: discovery,
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )

        let started = try await manager.start()
        #expect(started == .running(ownership: .managedBySynora, pid: 5150, version: "0.6.5"))
        #expect(launcher.launchCount == 1)
        #expect(launcher.lastLaunchedArguments == ["serve"])
        #expect(launcher.lastLaunchedEnv["OLLAMA_MAX_LOADED_MODELS"] == "1")
        #expect(launcher.lastLaunchedEnv["OLLAMA_CONTEXT_LENGTH"] == "4096")
        #expect(launcher.lastLaunchedEnv["OLLAMA_HOST"] == "127.0.0.1:11434")

        // Calling start() again must NOT spawn a duplicate instance
        let second = try await manager.start()
        #expect(second == .running(ownership: .managedBySynora, pid: 5150, version: "0.6.5"))
        #expect(launcher.launchCount == 1)

        // Stop safely terminates only our managed handle
        flag.running = false
        let stopped = try await manager.stop()
        #expect(stopped == .stopped)
        #expect(launcher.lastHandle?.terminateCallCount == 1)
    }

    @Test("Marks config changes as restart-required while managed runtime is running")
    func configRestartFlag() async throws {
        final class Flag: @unchecked Sendable { var up = false }
        let flag = Flag()
        let http = MockHTTPClient(dataHandler: { _ in
            if flag.up { return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8)) }
            throw InferenceError.networkUnavailable(detail: "down")
        })
        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = { flag.up = true }
        let manager = OllamaRuntimeManager(
            discovery: OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"])),
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )

        _ = try await manager.start()
        #expect(await manager.requiresRestartForConfig() == false)

        var updated = await manager.currentConfig()
        updated.defaultContextLength = 8192
        try await manager.updateConfig(updated)
        #expect(await manager.requiresRestartForConfig() == true)
    }

    @Test("Detects unexpected managed process crash and transitions state safely")
    func unexpectedTerminationHandling() async throws {
        final class Flag: @unchecked Sendable { var up = false }
        let flag = Flag()
        let http = MockHTTPClient(dataHandler: { _ in
            if flag.up { return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8)) }
            throw InferenceError.networkUnavailable(detail: "down")
        })
        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = { flag.up = true }

        var config = OllamaRuntimeConfig()
        config.autoRestartOnCrash = false
        let manager = OllamaRuntimeManager(
            config: config,
            discovery: OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"])),
            processLauncher: launcher,
            httpClient: http,
            logger: LogStore()
        )

        _ = try await manager.start()
        flag.up = false
        launcher.lastHandle?.simulateCrash(exitCode: 137)

        for _ in 0..<20 {
            if case .failed = await manager.currentState() { break }
            try await Task.sleep(for: .milliseconds(20))
        }

        if case .failed(let message) = await manager.currentState() {
            #expect(message.contains("137"))
        } else {
            Issue.record("Expected failed state after unexpected process termination")
        }
    }

    @Test("OllamaInstaller discovers Homebrew, invokes structured brew args, and blocks unsafe uninstalls")
    func ollamaInstallerSafetyAndFlow() async throws {
        let checker = MockExecutableChecker(executables: ["/opt/homebrew/bin/brew"])
        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = {
            // Simulate immediate exit 0 after brew output
            Task {
                try? await Task.sleep(for: .milliseconds(10))
                launcher.lastHandle?.terminate()
            }
        }
        let installer = OllamaInstaller(fileChecker: checker, processLauncher: launcher, logger: LogStore())
        #expect(installer.discoverHomebrewPath() == "/opt/homebrew/bin/brew")

        try await installer.installViaHomebrew { _ in }
        #expect(launcher.lastLaunchedPath == "/opt/homebrew/bin/brew")
        #expect(launcher.lastLaunchedArguments == ["install", "ollama"])

        // Must refuse uninstall if an external Ollama server is running
        let brewInstall = RuntimeInstallation(executablePath: "/opt/homebrew/bin/ollama", source: .homebrewAppleSilicon)
        await #expect(throws: OllamaInstallerError.externalRuntimeRunning) {
            try await installer.uninstallViaHomebrew(installation: brewInstall, ownership: .externalAttachOnly) { _ in }
        }

        // Must refuse Homebrew uninstall if Ollama came from Ollama.app
        let appInstall = RuntimeInstallation(executablePath: "/Applications/Ollama.app/Contents/Resources/ollama", source: .officialMacApp)
        await #expect(throws: OllamaInstallerError.nonHomebrewInstallation(source: .officialMacApp, path: appInstall.executablePath)) {
            try await installer.uninstallViaHomebrew(installation: appInstall, ownership: .none) { _ in }
        }

        // Clean Homebrew uninstall when stopped
        try await installer.uninstallViaHomebrew(installation: brewInstall, ownership: .none) { _ in }
        #expect(launcher.lastLaunchedArguments == ["uninstall", "ollama"])
    }
}
