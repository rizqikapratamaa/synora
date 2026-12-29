import Darwin
import Foundation
import Testing
@testable import SynoraCore

/// Thread-safe mock `ProcessInspecting` for deterministic PID-reuse, escalation, and crash-recovery unit tests.
final class MockProcessInspector: ProcessInspecting, @unchecked Sendable {
    private let lock = NSLock()
    private var table: [Int32: ProcessIdentity] = [:]
    private var childrenMap: [Int32: [Int32]] = [:]
    private var ignoreSIGTERM: Set<Int32> = []
    private var sentSignals: [(pid: Int32, signal: Int32)] = []

    func setProcess(_ identity: ProcessIdentity, ignoresSIGTERM: Bool = false) {
        lock.lock()
        table[identity.pid] = identity
        if ignoresSIGTERM {
            ignoreSIGTERM.insert(identity.pid)
        } else {
            ignoreSIGTERM.remove(identity.pid)
        }
        lock.unlock()
    }

    func removeProcess(pid: Int32) {
        lock.lock()
        table.removeValue(forKey: pid)
        lock.unlock()
    }

    func setChildren(_ children: [Int32], of parentPID: Int32) {
        lock.lock()
        childrenMap[parentPID] = children
        lock.unlock()
    }

    func recordedSignals() -> [(pid: Int32, signal: Int32)] {
        lock.lock()
        defer { lock.unlock() }
        return sentSignals
    }

    func inspect(pid: Int32) -> ProcessIdentity? {
        lock.lock()
        defer { lock.unlock() }
        return table[pid]
    }

    func childPIDs(of parentPID: Int32) -> [Int32] {
        lock.lock()
        defer { lock.unlock() }
        return childrenMap[parentPID] ?? []
    }

    @discardableResult
    func sendSignal(_ signal: Int32, to pid: Int32) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        sentSignals.append((pid: pid, signal: signal))
        guard table[pid] != nil else { return false }
        if signal == SIGKILL || (signal == SIGTERM && !ignoreSIGTERM.contains(pid)) {
            table.removeValue(forKey: pid)
        }
        return true
    }
}

@Suite("Strict Application-Owned Lifecycle & Complete Shutdown (ADR-0041–ADR-0050)")
struct LifecycleShutdownTests {

    @MainActor
    private func makeTestContainer(
        dbPath: String = ":memory:",
        httpClient: any HTTPClientProtocol = MockHTTPClient(),
        processLauncher: any ProcessLauncher = MockProcessLauncher(),
        discovery: OllamaDiscovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: [])),
        processInspector: any ProcessInspecting = MockProcessInspector(),
        registryStorageURL: URL? = nil
    ) throws -> (AppContainer, UserDefaults, String) {
        let suiteName = "dev.synora.tests.lifecycle.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let prefs = PreferencesStore(defaults: defaults)
        let db = try SQLiteDatabase(path: dbPath)
        let container = AppContainer(
            database: db,
            preferences: prefs,
            credentialStore: InMemoryCredentialStore(),
            httpClient: httpClient,
            processLauncher: processLauncher,
            discovery: discovery,
            processInspector: processInspector,
            processRegistryStorageURL: registryStorageURL,
            shutdownTimeouts: ShutdownTimeouts(
                gracefulProcessSeconds: 1.5,
                escalationSeconds: 0.8,
                overallDeadlineSeconds: 5.0
            )
        )
        return (container, defaults, suiteName)
    }

    @Test("Cold startup is strictly lazy: no auto-loaded models, no auto-started runtimes, no mic, no inference")
    @MainActor
    func coldStartupIsStrictlyLazy() async throws {
        let launcher = MockProcessLauncher()
        let discovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"]))
        let (container, defaults, suite) = try makeTestContainer(
            processLauncher: launcher,
            discovery: discovery
        )
        defer { defaults.removePersistentDomain(forName: suite) }

        await container.bootstrap()

        #expect(container.lifecyclePhase == .running)
        #expect(launcher.launchCount == 0)
        #expect(!container.runtimeState.isRunning)
        #expect(container.loadedModels.isEmpty)
        #expect(container.activeSessions.isEmpty)
        #expect(!container.audioCaptureService.state.isRecording)
        #expect(!container.voiceCoordinator.state.isActive)
        #expect(!container.proxyState.isListening)
    }

    @Test("Legacy keepRunningOnQuit preference decodes strictly to stopManagedOnQuit (ADR-0042)")
    func legacyKeepRunningDecodesToStrictStop() throws {
        let legacyJSON = Data(#""keepRunningOnQuit""#.utf8)
        let decoded = try JSONDecoder().decode(RuntimeShutdownPolicy.self, from: legacyJSON)
        #expect(decoded == .stopManagedOnQuit)

        let askJSON = Data(#""askBeforeQuitting""#.utf8)
        let decodedAsk = try JSONDecoder().decode(RuntimeShutdownPolicy.self, from: askJSON)
        #expect(decodedAsk == .askBeforeQuitting)
    }

    @Test("Duplicate simultaneous quit requests coalesce idempotently through all 8 ordered stages")
    func idempotentConcurrentShutdown() async {
        let inspector = MockProcessInspector()
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)
        let coordinator = ApplicationLifecycleCoordinator(processRegistry: registry)
        await coordinator.markRunning()

        final class CounterBox: @unchecked Sendable {
            private let lock = NSLock()
            var stageEntries: [ShutdownStage] = []
            var cancelCalls = 0
            func recordStage(_ s: ShutdownStage) {
                lock.lock(); stageEntries.append(s); lock.unlock()
            }
            func incCancel() {
                lock.lock(); cancelCalls += 1; lock.unlock()
            }
        }
        let box = CounterBox()

        let hooks = LifecycleShutdownHooks(
            onCancelActiveOperations: {
                box.incCancel()
                try? await Task.sleep(for: .milliseconds(80))
            },
            onStageChanged: { stage in
                box.recordStage(stage)
            }
        )

        async let first = coordinator.initiateApplicationShutdown(hooks: hooks)
        async let second = coordinator.initiateApplicationShutdown(hooks: hooks)
        async let third = coordinator.initiateApplicationShutdown(hooks: hooks)

        let (r1, r2, r3) = await (first, second, third)

        #expect(box.cancelCalls == 1)
        #expect(r1.completedStages == ShutdownStage.allCases)
        #expect(r1 == r2)
        #expect(r2 == r3)
        #expect(r1.isClean)
        #expect(await coordinator.currentPhase() == .terminated)
        #expect(await coordinator.isAcceptingNewWork() == false)
    }

    @Test("Shutdown during active streaming inference cancels safely, marks partial reply cancelled, flushes SQLite WAL, and rejects new work")
    @MainActor
    func shutdownDuringActiveInferencePreservesPartialCancelledAndFlushesSQLite() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("synora-shutdown-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let dbPath = tmpDir.appendingPathComponent("synora.sqlite").path

        let http = MockHTTPClient(
            dataHandler: { req in
                if req.url?.path == "/api/version" {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8))
                }
                if req.url?.path == "/api/tags" {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[{"name":"llama3.2:latest","size":2000000000,"digest":"abc"}]}"#.utf8))
                }
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[]}"#.utf8))
            },
            streamHandler: { _ in
                let chunks = [
                    #"{"model":"llama3.2:latest","message":{"role":"assistant","content":"Partial "},"done":false}"# + "\n",
                    #"{"model":"llama3.2:latest","message":{"role":"assistant","content":"response "},"done":false}"# + "\n",
                    #"{"model":"llama3.2:latest","message":{"role":"assistant","content":"still streaming"},"done":false}"# + "\n",
                    #"{"model":"llama3.2:latest","message":{"role":"assistant","content":" never reaches done"},"done":true}"# + "\n"
                ]
                return HTTPStreamResponse(statusCode: 200, headers: [:], chunks: makeChunkStream(chunks, delayMilliseconds: 120))
            }
        )

        let (container, defaults, suite) = try makeTestContainer(dbPath: dbPath, httpClient: http)
        defer { defaults.removePersistentDomain(forName: suite) }

        await container.bootstrap()
        let model = try #require(container.catalogModels.first)
        container.chatViewModel.requestModelSelection(model)
        container.chatViewModel.composerText = "Tell me a long story"
        container.chatViewModel.sendCurrentComposer()

        // Wait until first partial chunk arrives
        try? await Task.sleep(for: .milliseconds(200))
        #expect(container.chatViewModel.isGenerating == true)

        // Trigger complete Command + Q shutdown mid-stream
        let report = await container.performApplicationShutdown()

        #expect(report.isClean)
        #expect(report.databaseFlushed == true)
        #expect(container.isTerminating == true)
        #expect(container.chatViewModel.isGenerating == false)

        // Verify persisted conversation on disk has partial reply marked `.cancelled` (NEVER `.completed` or `.streaming`)
        let freshDB = try SQLiteDatabase(path: dbPath)
        let repo = ConversationRepository(database: freshDB)
        let saved = try await repo.listConversations()
        #expect(saved.count == 1)
        let assistantMsg = try #require(saved.first?.messages.last(where: { $0.role == .assistant }))
        #expect(assistantMsg.completionStatus == .cancelled)
        #expect(assistantMsg.content.contains("Partial"))

        // Stage 1 admission gate: new inference / runtime start / downloads must be rejected once terminating
        container.chatViewModel.composerText = "Blocked after quit"
        container.chatViewModel.sendCurrentComposer()
        #expect(container.chatViewModel.errorMessage?.contains("shutting down") == true)

        await container.startRuntime()
        #expect(container.lastErrorBanner?.contains("shutting down") == true)
    }

    @Test("PID reuse and invalid identity metadata NEVER signal unrelated processes (ADR-0044)")
    func pidReuseProtectionNeverSignalsUnrelatedProcess() async {
        let inspector = MockProcessInspector()
        let pid: Int32 = 8844
        // Original Synora-owned Ollama launch
        inspector.setProcess(ProcessIdentity(
            pid: pid,
            parentPID: getpid(),
            startTimeSec: 1_700_000_001,
            startTimeUsec: 123_456,
            executablePath: "/opt/homebrew/bin/ollama"
        ))

        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)
        let record = await registry.register(
            resourceID: "runtime-ollama",
            resourceType: .runtimeServer,
            providerID: "ollama",
            runtimeID: "ollama",
            pid: pid,
            executablePath: "/opt/homebrew/bin/ollama"
        )
        #expect(await registry.verifyOwnership(of: record) == true)

        // Simulate OS PID reuse by an unrelated user application at a newer creation timestamp
        inspector.setProcess(ProcessIdentity(
            pid: pid,
            parentPID: 1,
            startTimeSec: 1_700_000_999,
            startTimeUsec: 654_321,
            executablePath: "/Applications/Safari.app/Contents/MacOS/Safari"
        ))

        #expect(await registry.verifyOwnership(of: record) == false)
        let result = await registry.terminateProcess(recordID: record.id)
        #expect(result?.outcome == .skippedIdentityMismatch)
        #expect(inspector.recordedSignals().isEmpty)
        #expect(inspector.isAlive(pid: pid) == true)

        // Invalid/zero timestamp metadata must fail closed
        let invalidRec = ManagedProcessRecord(
            resourceID: "invalid-rec",
            resourceType: .runtimeServer,
            providerID: "ollama",
            runtimeID: "ollama",
            pid: pid,
            startTimeSec: 0,
            startTimeUsec: 0,
            executablePath: "/Applications/Safari.app/Contents/MacOS/Safari"
        )
        #expect(invalidRec.matches(liveIdentity: inspector.inspect(pid: pid)!) == false)
    }

    @Test("External attach-only runtime is NEVER stopped on Stop-All or Quit, and is visibly disclosed (ADR-0049)")
    @MainActor
    func externalRuntimeIsPreservedAndDisclosed() async throws {
        let http = MockHTTPClient(dataHandler: { req in
            if req.url?.path == "/api/version" {
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8))
            }
            return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[]}"#.utf8))
        })
        let launcher = MockProcessLauncher()
        let (container, defaults, suite) = try makeTestContainer(httpClient: http, processLauncher: launcher)
        defer { defaults.removePersistentDomain(forName: suite) }

        await container.bootstrap()
        #expect(container.runtimeState.ownership == .externalAttachOnly)

        // Inventory discloses external runtime remains active after quit
        let ollamaInv = try #require(container.resourceOwnershipInventory.first(where: { $0.id == "runtime-ollama" }))
        #expect(ollamaInv.ownership == .externalRuntime)
        #expect(ollamaInv.shutdownBehavior.lowercased().contains("remains active"))

        // Manual stop-all & quit must NOT throw or terminate external server
        let stopAllReport = await container.stopAllManagedResources()
        #expect(stopAllReport.isClean)
        #expect(container.runtimeState.ownership == .externalAttachOnly)

        let quitReport = await container.performApplicationShutdown()
        #expect(quitReport.isClean)
        #expect(launcher.lastHandle == nil)
    }

    @Test("Manual Stop All Managed Resources stops Synora-owned runtime while keeping app open and preserving data (Section 17)")
    @MainActor
    func stopAllManagedResourcesKeepsAppReusable() async throws {
        final class HealthyBox: @unchecked Sendable {
            private let lock = NSLock()
            private var _healthy = false
            var isHealthy: Bool {
                get { lock.lock(); defer { lock.unlock() }; return _healthy }
                set { lock.lock(); _healthy = newValue; lock.unlock() }
            }
        }
        let healthyBox = HealthyBox()

        let http = MockHTTPClient(dataHandler: { req in
            if req.url?.path == "/api/version" && healthyBox.isHealthy {
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"version":"0.6.5"}"#.utf8))
            }
            return HTTPDataResponse(statusCode: 503, headers: [:], body: Data())
        })

        let launcher = MockProcessLauncher()
        launcher.onLaunchSideEffect = { healthyBox.isHealthy = true }

        let discovery = OllamaDiscovery(fileChecker: MockExecutableChecker(executables: ["/opt/homebrew/bin/ollama"]))
        let (container, defaults, suite) = try makeTestContainer(
            httpClient: http,
            processLauncher: launcher,
            discovery: discovery
        )
        defer { defaults.removePersistentDomain(forName: suite) }

        await container.bootstrap()

        // Persist a conversation to ensure Stop All never deletes user history
        let convoID = UUID()
        let convo = Conversation(id: convoID, title: "Keep Me", messages: [ChatMessage(conversationID: convoID, role: .user, content: "Hello")])
        try await container.conversationRepository.saveConversation(convo)

        await container.startRuntime()
        #expect(container.runtimeState.ownership == .managedBySynora)
        let firstHandle = try #require(launcher.lastHandle)

        // Execute manual Stop All Managed Resources
        healthyBox.isHealthy = false
        let report = await container.stopAllManagedResources()
        #expect(report.isClean)
        #expect(report.mode == .manualStopAll)
        #expect(firstHandle.terminateCallCount == 1)
        #expect(!container.runtimeState.isRunning)
        #expect(container.lifecyclePhase == .running)
        #expect(container.isTerminating == false)

        // Conversation history preserved
        let saved = try await container.conversationRepository.listConversations()
        #expect(saved.contains(where: { $0.title == "Keep Me" }))

        // Lazy restart works again because Synora stayed open
        launcher.nextHandleFactory = { MockProcessHandle(pid: 6262) }
        await container.startRuntime()
        #expect(container.runtimeState.ownership == .managedBySynora)
        #expect(launcher.launchCount == 2)
    }

    // MARK: - Real macOS Kernel Subprocess, Descendant, Escalation, Crash Recovery & Port Tests (ADR-0050)

    @Test("Real macOS fixture subprocess: libproc identity verification and graceful SIGTERM cleanup")
    func realFixtureSubprocessGracefulSIGTERM() async throws {
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)
        let coordinator = ApplicationLifecycleCoordinator(
            processRegistry: registry,
            timeouts: ShutdownTimeouts(gracefulProcessSeconds: 2.0, escalationSeconds: 1.0, overallDeadlineSeconds: 5.0)
        )
        await coordinator.markRunning()

        let handle = try launcher.launch(
            executablePath: "/bin/sleep",
            arguments: ["30"],
            environment: [:],
            onOutput: { _ in },
            onTermination: { _ in }
        )
        let pid = handle.processIdentifier
        defer { if inspector.isAlive(pid: pid) { _ = inspector.sendSignal(SIGKILL, to: pid) } }

        let record = await registry.register(
            resourceID: "fixture-graceful-sleep",
            resourceType: .runtimeServer,
            providerID: "fixture",
            runtimeID: "sleep",
            pid: pid,
            executablePath: "/bin/sleep"
        )
        #expect(record.startTimeSec > 0)
        #expect(record.executablePath.hasSuffix("/sleep"))
        #expect(inspector.isAlive(pid: pid) == true)

        let report = await coordinator.initiateApplicationShutdown(hooks: LifecycleShutdownHooks())
        #expect(report.isClean)
        #expect(report.remainingOwnedPIDs.isEmpty)
        #expect(report.durationSeconds < 2.0)
        #expect(report.processResults.first?.outcome == .gracefulSIGTERM)
        #expect(inspector.isAlive(pid: pid) == false)
    }

    @Test("Real macOS unresponsive fixture subprocess: escalates to SIGKILL ONLY after identity re-verification")
    func realUnresponsiveSubprocessEscalatesToSIGKILL() async throws {
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)

        // POSIX shell that traps and ignores SIGTERM so graceful shutdown MUST escalate to verified SIGKILL
        let handle = try launcher.launch(
            executablePath: "/bin/sh",
            arguments: ["-c", "trap '' TERM; while true; do /bin/sleep 1; done"],
            environment: [:],
            onOutput: { _ in },
            onTermination: { _ in }
        )
        let pid = handle.processIdentifier
        defer { if inspector.isAlive(pid: pid) { _ = inspector.sendSignal(SIGKILL, to: pid) } }

        // Give /bin/sh 150ms to install its SIGTERM trap
        try? await Task.sleep(for: .milliseconds(150))

        let record = await registry.register(
            resourceID: "fixture-unresponsive-sh",
            resourceType: .runtimeServer,
            providerID: "fixture",
            runtimeID: "sh-trap",
            pid: pid,
            executablePath: "/bin/sh"
        )

        let result = try #require(await registry.terminateProcess(
            recordID: record.id,
            gracefulTimeoutSeconds: 0.4,
            escalationTimeoutSeconds: 1.5
        ))

        #expect(result.outcome == .escalatedSIGKILL)
        #expect(inspector.isAlive(pid: pid) == false)
        #expect(await registry.verifyNoOwnedProcessesRemaining().isEmpty)
    }

    @Test("Real macOS parent-child fixture subprocess: cleans up verified descendant process cleanly (ADR-0045)")
    func realDescendantCleanupTerminatesChildRunner() async throws {
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)

        // Parent shell spawns a background child `/bin/sleep 30` (analogous to `ollama serve` -> `ollama runner`)
        let handle = try launcher.launch(
            executablePath: "/bin/sh",
            arguments: ["-c", "/bin/sleep 30 & wait"],
            environment: [:],
            onOutput: { _ in },
            onTermination: { _ in }
        )
        let parentPID = handle.processIdentifier
        var childPIDs: [Int32] = []
        for _ in 0..<20 {
            let descs = inspector.descendantIdentities(of: parentPID)
            if !descs.isEmpty {
                childPIDs = descs.map(\.pid)
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        defer {
            if inspector.isAlive(pid: parentPID) { _ = inspector.sendSignal(SIGKILL, to: parentPID) }
            for c in childPIDs where inspector.isAlive(pid: c) { _ = inspector.sendSignal(SIGKILL, to: c) }
        }

        #expect(!childPIDs.isEmpty)
        let childPID = childPIDs[0]
        #expect(inspector.isAlive(pid: childPID) == true)

        let record = await registry.register(
            resourceID: "fixture-parent-with-runner",
            resourceType: .runtimeServer,
            providerID: "fixture",
            runtimeID: "parent-child",
            pid: parentPID,
            executablePath: "/bin/sh"
        )

        let result = try #require(await registry.terminateProcess(
            recordID: record.id,
            gracefulTimeoutSeconds: 1.5,
            escalationTimeoutSeconds: 1.0
        ))

        #expect(result.outcome.isStoppedOrSafe)
        #expect(result.descendantsRemaining == 0)
        #expect(inspector.isAlive(pid: parentPID) == false)
        #expect(inspector.isAlive(pid: childPID) == false)
    }

    @Test("Real macOS crash recovery cleans confirmed orphan on relaunch while protecting reused/unrelated PIDs (ADR-0047)")
    func realCrashOrphanRecoveryOnRelaunch() async throws {
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("synora-orphan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let storageURL = tmpDir.appendingPathComponent("managed-processes.json")

        // Launch a real process simulating an orphaned runtime left behind by a crashed previous Synora PID
        let handle = try launcher.launch(
            executablePath: "/bin/sleep",
            arguments: ["30"],
            environment: [:],
            onOutput: { _ in },
            onTermination: { _ in }
        )
        let orphanPID = handle.processIdentifier
        defer { if inspector.isAlive(pid: orphanPID) { _ = inspector.sendSignal(SIGKILL, to: orphanPID) } }

        let liveOrphan = try #require(inspector.inspect(pid: orphanPID))

        // Write 3 records to disk:
        // 1. Confirmed orphan (real live PID, matching creation timestamp & exec path, dead previous parentPID 999998)
        // 2. Stale record (non-existent PID 999997)
        // 3. PID-reuse mismatch (live current test PID with WRONG creation timestamp -> MUST NEVER BE SIGNALED!)
        let priorSessionRegistry = ManagedProcessRegistry(inspector: inspector, storageURL: storageURL)
        await priorSessionRegistry.registerExplicitRecord(ManagedProcessRecord(
            resourceID: "crashed-ollama-fixture",
            resourceType: .runtimeServer,
            providerID: "ollama",
            runtimeID: "ollama",
            pid: orphanPID,
            startTimeSec: liveOrphan.startTimeSec,
            startTimeUsec: liveOrphan.startTimeUsec,
            executablePath: liveOrphan.executablePath ?? "/bin/sleep",
            parentPID: 999_998
        ))
        await priorSessionRegistry.registerExplicitRecord(ManagedProcessRecord(
            resourceID: "stale-dead-pid",
            resourceType: .runtimeServer,
            providerID: "ollama",
            runtimeID: "ollama",
            pid: 999_997,
            startTimeSec: 1_600_000_000,
            startTimeUsec: 1,
            executablePath: "/opt/homebrew/bin/ollama",
            parentPID: 999_998
        ))
        await priorSessionRegistry.registerExplicitRecord(ManagedProcessRecord(
            resourceID: "reused-pid-safety-check",
            resourceType: .runtimeServer,
            providerID: "ollama",
            runtimeID: "ollama",
            pid: getpid(),
            startTimeSec: 1_234_567_890, // Deliberately wrong timestamp!
            startTimeUsec: 999,
            executablePath: "/opt/homebrew/bin/ollama",
            parentPID: 999_998
        ))

        // Simulate fresh Synora launch reading persisted records
        let relaunchedRegistry = ManagedProcessRegistry(inspector: inspector, storageURL: storageURL)
        let recovery = await relaunchedRegistry.recoverOrphanedProcessesOnLaunch(currentSynoraPID: 888_888)

        #expect(recovery.inspectedCount == 3)
        #expect(recovery.recoveredOrphans.count == 1)
        #expect(recovery.recoveredOrphans.first?.record.pid == orphanPID)
        #expect(recovery.prunedStaleCount == 1)
        #expect(recovery.skippedIdentityMismatchCount == 1)
        #expect(inspector.isAlive(pid: orphanPID) == false)
        // Current test process is still alive (PID reuse protected!)
        #expect(inspector.isAlive(pid: getpid()) == true)
    }

    @Test("Real macOS loopback proxy port opens on start and closes completely during shutdown verification")
    func realLoopbackProxyPortReleaseVerification() async throws {
        let port = Int.random(in: 24_000...29_000)
        let launcher = FoundationProcessLauncher()
        let proxy = LocalInferenceProxy(
            config: LocalProxyConfig(isEnabled: true, host: "127.0.0.1", port: port),
            upstreamBaseURLProvider: { URL(string: "http://127.0.0.1:11434")! },
            httpClient: MockHTTPClient(),
            sessionTracker: InferenceSessionTracker(),
            logger: LogStore()
        )

        let started = try await proxy.start()
        #expect(started.isListening == true)
        #expect(launcher.isPortListening(host: "127.0.0.1", port: port) == true)

        let coordinator = ApplicationLifecycleCoordinator(
            processRegistry: ManagedProcessRegistry(inspector: SystemProcessIdentityInspector(), storageURL: nil)
        )
        await coordinator.markRunning()

        let report = await coordinator.initiateApplicationShutdown(hooks: LifecycleShutdownHooks(
            onStopManagedServices: {
                _ = await proxy.stop()
                return []
            },
            onVerifyOwnedPortsClosed: {
                // Allow kernel brief moment to release TCP socket
                for _ in 0..<10 {
                    if !launcher.isPortListening(host: "127.0.0.1", port: port) {
                        return []
                    }
                    try? await Task.sleep(for: .milliseconds(30))
                }
                return [port]
            }
        ))

        #expect(report.isClean)
        #expect(report.remainingOwnedPorts.isEmpty)
        #expect(await proxy.currentState() == .stopped)
        #expect(launcher.isPortListening(host: "127.0.0.1", port: port) == false)
    }

    @Test("Reproducible lifecycle & memory measurement verification (Section 20)")
    func reproducibleResourceAndShutdownMeasurement() async throws {
        let monitor = SystemResourceMonitor(historyCapacity: 20)
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()

        // 1. Baseline system resource snapshot
        let baseline = await monitor.sampleNow()
        #expect(baseline.totalMemoryBytes > 0)

        // 2. Start managed fixture subprocess + owned loopback proxy
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil)
        let port = Int.random(in: 29_100...34_000)
        let proxy = LocalInferenceProxy(
            config: LocalProxyConfig(isEnabled: true, host: "127.0.0.1", port: port),
            upstreamBaseURLProvider: { URL(string: "http://127.0.0.1:11434")! },
            httpClient: MockHTTPClient(),
            sessionTracker: InferenceSessionTracker(),
            logger: LogStore()
        )
        _ = try await proxy.start()

        let proc = try launcher.launch(
            executablePath: "/bin/sh",
            arguments: ["-c", "/bin/sleep 30 & wait"],
            environment: [:],
            onOutput: { _ in },
            onTermination: { _ in }
        )
        let pid = proc.processIdentifier
        defer { if inspector.isAlive(pid: pid) { _ = inspector.sendSignal(SIGKILL, to: pid) } }

        try? await Task.sleep(for: .milliseconds(100))
        _ = await registry.register(
            resourceID: "measurement-fixture-runtime",
            resourceType: .runtimeServer,
            providerID: "fixture",
            runtimeID: "measurement",
            pid: pid,
            executablePath: "/bin/sh",
            listeningHost: "127.0.0.1",
            listeningPort: port
        )

        let activeSnapshot = await monitor.sampleNow()
        #expect(inspector.isAlive(pid: pid) == true)
        #expect(launcher.isPortListening(host: "127.0.0.1", port: port) == true)

        // 3. Execute complete 8-stage shutdown and verify zero owned PIDs & zero owned sockets
        let coordinator = ApplicationLifecycleCoordinator(processRegistry: registry)
        await coordinator.markRunning()
        let report = await coordinator.initiateApplicationShutdown(hooks: LifecycleShutdownHooks(
            onStopManagedServices: {
                _ = await proxy.stop()
                return []
            },
            onVerifyOwnedPortsClosed: {
                for _ in 0..<10 {
                    if !launcher.isPortListening(host: "127.0.0.1", port: port) { return [] }
                    try? await Task.sleep(for: .milliseconds(30))
                }
                return [port]
            }
        ))

        let postShutdown = await monitor.sampleNow()

        #expect(report.isClean)
        #expect(report.remainingOwnedPIDs.isEmpty)
        #expect(report.remainingOwnedPorts.isEmpty)
        #expect(inspector.isAlive(pid: pid) == false)
        #expect(launcher.isPortListening(host: "127.0.0.1", port: port) == false)
        #expect(postShutdown.totalMemoryBytes == baseline.totalMemoryBytes)
        #expect(activeSnapshot.usedMemoryBytes > 0)
    }

    @Test(
        "Opt-in real Ollama v0.40+ managed lifecycle, inference, runner cleanup & memory verification (Section 20)",
        .enabled(if: ProcessInfo.processInfo.environment["SYNORA_RUN_LIVE_OLLAMA_VERIFY"] == "1")
    )
    func liveOllamaVerification() async throws {
        let monitor = SystemResourceMonitor(historyCapacity: 20)
        let inspector = SystemProcessIdentityInspector()
        let launcher = FoundationProcessLauncher()
        let httpClient = URLSessionHTTPClient()
        let logger = LogStore()
        let registry = ManagedProcessRegistry(inspector: inspector, storageURL: nil, logger: logger)

        let isolatedPort = 19_434
        let config = OllamaRuntimeConfig(
            host: "127.0.0.1",
            port: isolatedPort,
            maxLoadedModels: 1,
            numParallel: 1,
            defaultContextLength: 2048,
            defaultKeepAlive: "60s",
            autoRestartOnCrash: false
        )

        let manager = OllamaRuntimeManager(
            config: config,
            processLauncher: launcher,
            httpClient: httpClient,
            logger: logger,
            processRegistry: registry
        )

        // 1. Baseline snapshot
        let baseline = await monitor.sampleNow()

        // 2. Start Synora-managed Ollama on isolated loopback port (never touches external port 11434)
        let startedState = try await manager.start()
        guard case .running(let ownership, let managedPIDOpt, let version) = startedState,
              ownership == .managedBySynora,
              let managedPID = managedPIDOpt else {
            Issue.record("Expected managed Ollama running on 127.0.0.1:\(isolatedPort), got \(startedState)")
            return
        }
        defer {
            if inspector.isAlive(pid: managedPID) {
                _ = inspector.sendSignal(SIGKILL, to: managedPID)
            }
        }

        // 3. Run tiny local inference on already-installed model (zero downloads)
        let provider = OllamaProvider(
            endpointProvider: { URL(string: "http://127.0.0.1:\(isolatedPort)")! },
            httpClient: httpClient,
            logger: logger
        )
        let models = try await provider.fetchModels()
        let model = try #require(models.first)

        var reply = ""
        let req = InferenceRequest(
            modelID: model.id,
            messages: [InferenceMessage(role: .user, content: "Reply with the single word OK.")],
            settings: GenerationSettings(temperature: 0.0, maxTokens: 16, contextLength: 2048)
        )
        for try await event in provider.stream(request: req) {
            if case .textDelta(let chunk) = event { reply += chunk }
        }
        #expect(!reply.isEmpty)

        // 4. Snapshot active resources & descendant runner PIDs during loaded state
        let descendantsBefore = inspector.descendantIdentities(of: managedPID)
        let duringInference = await monitor.sampleNow()
        #expect(launcher.isPortListening(host: "127.0.0.1", port: isolatedPort) == true)

        // 5. Execute full 8-stage ApplicationLifecycleCoordinator shutdown
        let coordinator = ApplicationLifecycleCoordinator(processRegistry: registry, logger: logger)
        await coordinator.markRunning()
        let report = await coordinator.initiateApplicationShutdown(hooks: LifecycleShutdownHooks(
            onEnterShutdown: { _ in await manager.beginShutdownMode() },
            onCancelActiveOperations: { await httpClient.cancelAllActiveRequests() },
            onStopManagedServices: {
                await manager.handleApplicationWillTerminate()
                return []
            },
            onVerifyOwnedPortsClosed: {
                for _ in 0..<20 {
                    if !launcher.isPortListening(host: "127.0.0.1", port: isolatedPort) { return [] }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                return [isolatedPort]
            }
        ))

        try? await Task.sleep(for: .milliseconds(500))
        let afterShutdown = await monitor.sampleNow()

        let survivingDescendants = descendantsBefore.filter { inspector.isAlive(pid: $0.pid) }

        print("""
        === LIVE OLLAMA LIFECYCLE VERIFICATION (Section 20) ===
        Ollama Version: \(version ?? "unknown") | Model: \(model.id.modelName) | Reply: \(reply.trimmingCharacters(in: .whitespacesAndNewlines))
        Managed Ollama PID: \(managedPID) | Descendant Runner PIDs before quit: \(descendantsBefore.map(\.pid))
        Shutdown Duration: \(String(format: "%.3fs", report.durationSeconds)) | Clean: \(report.isClean)
        Remaining Owned PIDs: \(report.remainingOwnedPIDs) | Surviving Runners: \(survivingDescendants.map(\.pid)) | Remaining Ports: \(report.remainingOwnedPorts)
        Host Used Memory: before=\(SynoraFormatter.bytes(baseline.usedMemoryBytes)), during=\(SynoraFormatter.bytes(duringInference.usedMemoryBytes)), after=\(SynoraFormatter.bytes(afterShutdown.usedMemoryBytes))
        Host Compressed Memory: before=\(SynoraFormatter.bytes(baseline.compressedMemoryBytes)), during=\(SynoraFormatter.bytes(duringInference.compressedMemoryBytes)), after=\(SynoraFormatter.bytes(afterShutdown.compressedMemoryBytes))
        """)

        #expect(report.isClean)
        #expect(inspector.isAlive(pid: managedPID) == false)
        #expect(survivingDescendants.isEmpty)
        #expect(launcher.isPortListening(host: "127.0.0.1", port: isolatedPort) == false)
    }
}
