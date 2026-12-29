import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SynoraCore

private struct MockMicAuthorizer: MicrophoneAuthorizing {
    let status: MicrophonePermissionStatus
    let grantOnRequest: Bool
    func currentStatus() -> MicrophonePermissionStatus { status }
    func requestAccess() async -> Bool { grantOnRequest }
}

private func makeSolidPNGData(width: Int, height: Int) -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let cgImage = ctx.makeImage()!
    let data = NSMutableData()
    let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, cgImage, nil)
    CGImageDestinationFinalize(dest)
    return data as Data
}

@Suite("Multimodal — Audio, Speech, Vision, OCR, Attachments & Scheduler")
struct MultimodalExtensionTests {
    @Test("Audio capture enforces denied microphone authorization without starting engine")
    @MainActor
    func audioCapturePermissionDenied() async {
        let capture = NativeAudioCaptureService(
            authorizer: MockMicAuthorizer(status: .denied, grantOnRequest: false)
        )
        #expect(capture.permissionStatus == .denied)
        await #expect(throws: AudioCaptureError.permissionDenied) {
            try await capture.startRecording()
        }
        #expect(!capture.state.isRecording)
    }

    @Test("EnergyVoiceActivityDetector tracks speech start/end and suppresses triggers during assistant playback")
    func vadStateAndPlaybackSuppression() async {
        let vad = EnergyVoiceActivityDetector(config: VADConfig(
            isEnabled: true,
            speechThreshold: 0.1,
            silenceDurationSeconds: 1.0,
            minSpeechDurationSeconds: 0.5,
            maxUtteranceDurationSeconds: 10.0
        ))
        let t0 = Date()

        // Suppressed during assistant TTS playback
        #expect(await vad.evaluate(rmsLevel: 0.4, timestamp: t0, isAssistantSpeaking: true) == .suppressedDuringPlayback)

        // Silence -> Speech Started -> Continuing -> Trailing Silence -> Speech Ended
        #expect(await vad.evaluate(rmsLevel: 0.02, timestamp: t0, isAssistantSpeaking: false) == .silence)
        #expect(await vad.evaluate(rmsLevel: 0.25, timestamp: t0.addingTimeInterval(0.1), isAssistantSpeaking: false) == .speechStarted)
        #expect(await vad.evaluate(rmsLevel: 0.20, timestamp: t0.addingTimeInterval(0.8), isAssistantSpeaking: false) == .speechContinuing)
        #expect(await vad.evaluate(rmsLevel: 0.01, timestamp: t0.addingTimeInterval(1.0), isAssistantSpeaking: false) == .speechContinuing)
        #expect(await vad.evaluate(rmsLevel: 0.01, timestamp: t0.addingTimeInterval(2.2), isAssistantSpeaking: false) == .speechEnded)
    }

    @Test("SpeechModelArtifactManager downloads atomically, lists multilingual models, and deletes cleanly")
    func speechArtifactManagerLifecycle() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("synora-whisper-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeWeights = Data(repeating: 0xAB, count: 2048)
        let http = MockHTTPClient(streamHandler: { _ in
            HTTPStreamResponse(
                statusCode: 200,
                headers: ["content-length": "\(fakeWeights.count)"],
                chunks: AsyncThrowingStream { cont in
                    cont.yield(fakeWeights.prefix(1024))
                    cont.yield(fakeWeights.suffix(1024))
                    cont.finish()
                }
            )
        })

        let mgr = try SpeechModelArtifactManager(storageDirectory: tempDir, httpClient: http, logger: LogStore())
        // Verify multilingual Indonesian + English support in catalog (no English-only default)
        #expect(mgr.catalog().allSatisfy { $0.isMultilingual && $0.supportedLanguages.contains("id") && $0.supportedLanguages.contains("en") })

        let installed = try await mgr.download(artifactID: "whisper-tiny") { _ in }
        #expect(installed.actualSizeBytes == 2048)
        #expect(installed.verifiedSHA256 != nil)
        #expect((await mgr.listInstalled()).count == 1)

        try await mgr.delete(artifactID: "whisper-tiny")
        #expect((await mgr.listInstalled()).isEmpty)
    }

    @Test("Whisper JSON parsing, RTF calculation, transcript exporters, and OpenAI Local-Only block")
    func speechParsingRTFExportAndPrivacy() async throws {
        let whisperJSON = Data("""
        {
          "result": { "language": "id" },
          "transcription": [
            { "text": " Halo Synora,", "offsets": { "from": 0, "to": 1500 } },
            { "text": " apa kabar?", "offsets": { "from": 1500, "to": 3000 } }
          ]
        }
        """.utf8)
        let parsed = try WhisperCppSpeechProvider.parseWhisperJSON(whisperJSON)
        #expect(parsed.language == "id")
        #expect(parsed.segments.count == 2)
        #expect(parsed.text == "Halo Synora, apa kabar?")

        let metrics = SpeechRecognitionMetrics(
            audioDurationSeconds: 10.0,
            transcriptionDurationSeconds: 2.5,
            detectedLanguage: "id",
            segmentCount: 2
        )
        #expect(metrics.realTimeFactor == 0.25)

        let result = TranscriptionResult(
            text: parsed.text,
            segments: parsed.segments,
            detectedLanguage: "id",
            hasReliableTimestamps: true,
            providerID: .whisperCpp,
            providerName: "Whisper.cpp",
            modelName: "Whisper Small",
            metrics: metrics
        )
        let srt = try TranscriptExporter.export(result: result, editedFullText: result.text, format: .srt)
        #expect(srt.contains("00:00:00,000 --> 00:00:01,500"))
        let vtt = try TranscriptExporter.export(result: result, editedFullText: result.text, format: .webvtt)
        #expect(vtt.hasPrefix("WEBVTT"))

        // Without reliable timestamps, SRT must be rejected
        let noTimestampResult = TranscriptionResult(
            text: "Plain text",
            segments: [],
            detectedLanguage: "en",
            hasReliableTimestamps: false,
            providerID: .appleSpeech,
            providerName: "Apple Speech",
            modelName: "Native",
            metrics: metrics
        )
        #expect(throws: InferenceError.self) {
            _ = try TranscriptExporter.export(result: noTimestampResult, editedFullText: "Plain text", format: .srt)
        }

        // OpenAI cloud speech MUST be blocked in Local-Only Mode
        let cloudSTT = OpenAISpeechProvider(
            credentialStore: InMemoryCredentialStore(initial: [.openAI: "sk-test"]),
            httpClient: MockHTTPClient(),
            localOnlyModeProvider: { true }
        )
        let dummyFile = FileManager.default.temporaryDirectory.appendingPathComponent("dummy-\(UUID().uuidString).wav")
        try Data("RIFF".utf8).write(to: dummyFile)
        defer { try? FileManager.default.removeItem(at: dummyFile) }
        await #expect(throws: SpeechRecognitionError.cloudBlockedByLocalOnlyMode) {
            _ = try await cloudSTT.transcribe(audioURL: dummyFile, options: SpeechRecognitionOptions()) { _, _ in }
        }
    }

    @Test("VoiceSessionState enforces deterministic half-duplex state transitions")
    func voiceSessionStateMachineTransitions() {
        #expect(VoiceSessionState.canTransition(from: .idle, to: .recording))
        #expect(VoiceSessionState.canTransition(from: .recording, to: .transcribing))
        #expect(VoiceSessionState.canTransition(from: .transcribing, to: .preparingInference))
        #expect(VoiceSessionState.canTransition(from: .preparingInference, to: .generating))
        #expect(VoiceSessionState.canTransition(from: .generating, to: .speaking))
        #expect(VoiceSessionState.canTransition(from: .speaking, to: .completed))

        // Invalid jumps must be rejected
        #expect(!VoiceSessionState.canTransition(from: .idle, to: .speaking))
        #expect(!VoiceSessionState.canTransition(from: .transcribing, to: .speaking))
        #expect(!VoiceSessionState.canTransition(from: .recording, to: .generating))
    }

    @Test("ImageProcessingService validates magic bytes, resizes oversized images, preserves originals when requested, and strips metadata")
    func imageValidationAndResizing() throws {
        // Fake PNG bytes must fail validation
        let bogus = Data("This is plain text pretending to be PNG".utf8)
        #expect(throws: ImageProcessingError.invalidImageData) {
            _ = try ImageProcessingService.processImageData(bogus, fileName: "fake.png")
        }

        // Real 1600x800 PNG resized to max 512px -> 512x256
        let png = makeSolidPNGData(width: 1600, height: 800)
        let resized = try ImageProcessingService.processImageData(
            png,
            fileName: "screenshot.png",
            options: ImageProcessingOptions(maxDimensionPixels: 512, jpegQuality: 0.8, stripMetadataForCloud: true, preserveOriginalResolution: false),
            forCloudTransfer: true
        )
        #expect(resized.attachment.wasResized == true)
        #expect(resized.attachment.originalDimensions == ImageDimensions(width: 1600, height: 800))
        #expect(resized.attachment.processedDimensions == ImageDimensions(width: 512, height: 256))
        #expect(resized.attachment.metadataStripped == true)

        // Preserve original resolution option
        let original = try ImageProcessingService.processImageData(
            png,
            fileName: "screenshot.png",
            options: ImageProcessingOptions(maxDimensionPixels: 512, preserveOriginalResolution: true)
        )
        #expect(original.attachment.wasResized == false)
        #expect(original.attachment.processedDimensions == ImageDimensions(width: 1600, height: 800))
    }

    @Test("AttachmentStore preserves shared branch attachments and prunes only true orphans in SQLite v5")
    func attachmentReferenceCountingAndPruning() async throws {
        let db = try SQLiteDatabase(path: ":memory:")
        #expect(try await db.schemaVersion() == 5)

        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("synora-attach-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = try AttachmentStore(database: db, baseDirectory: tempDir)
        let repo = ConversationRepository(database: db)

        let c1 = UUID()
        let c2 = UUID()
        let m1 = ChatMessage(conversationID: c1, role: .user, content: "Original")
        let m2 = ChatMessage(conversationID: c2, role: .user, content: "Branched")
        try await repo.saveConversation(Conversation(id: c1, title: "Orig", messages: [m1]))
        try await repo.saveConversation(Conversation(id: c2, title: "Branch", messages: [m2]))

        let ref = StoredAttachmentReference(fileName: "img.png", mimeType: "image/png", byteCount: 4)
        _ = try await store.store(data: Data([1, 2, 3, 4]), reference: ref)
        try await store.link(attachmentID: ref.id, toMessageID: m1.id)
        try await store.link(attachmentID: ref.id, toMessageID: m2.id)
        #expect(try await store.referenceCount(for: ref.id) == 2)

        // Delete original conversation -> branch still references attachment, so pruning keeps it intact!
        try await repo.deleteConversation(id: c1)
        #expect(try await store.referenceCount(for: ref.id) == 1)
        #expect(try await store.pruneOrphanedAttachments() == 0)
        #expect(try await store.loadData(for: ref.id) == Data([1, 2, 3, 4]))

        // Delete branch conversation -> zero references remain, pruning removes orphaned disk blob!
        try await repo.deleteConversation(id: c2)
        #expect(try await store.referenceCount(for: ref.id) == 0)
        #expect(try await store.pruneOrphanedAttachments() == 1)
        #expect(try await store.loadData(for: ref.id) == nil)
    }

    @Test("MultimodalResourceScheduler enforces sequential heavy workloads and UsageAccounting records non-token usage")
    func resourceSchedulerAndMultimodalUsage() async throws {
        let scheduler = MultimodalResourceScheduler(policy: .conservative16GB, logger: LogStore())
        let sttTicket = try await scheduler.acquireSlot(kind: .speechRecognition, modelLabel: "whisper-small")

        // Second heavy workload must be rejected in conservative sequential mode
        await #expect(throws: ResourceSchedulerError.heavySlotBusy(activeLabel: "whisper-small")) {
            _ = try await scheduler.acquireSlot(kind: .languageInference, modelLabel: "qwen3-vl:8b")
        }

        // Lightweight native OCR / TTS remains allowed
        let ocrTicket = try await scheduler.acquireSlot(kind: .ocr, modelLabel: "Apple Vision")
        await scheduler.releaseSlot(ocrTicket)

        // Releasing STT frees heavy slot for LLM
        await scheduler.releaseSlot(sttTicket)
        let llmTicket = try await scheduler.acquireSlot(kind: .visionInference, modelLabel: "qwen3-vl:8b")
        #expect((await scheduler.activeTickets()).count == 1)
        await scheduler.releaseSlot(llmTicket)

        // Non-token multimodal accounting in SQLite v5
        let db = try SQLiteDatabase(path: ":memory:")
        let usage = UsageAccountingService(database: db)
        try await usage.recordMultimodal(MultimodalUsageRecord(
            providerID: .openAI,
            providerName: "OpenAI Audio",
            modelName: "whisper-1",
            executionLocation: .cloud,
            kind: .speechRecognitionAudioSeconds,
            quantity: 42.5,
            unitLabel: "seconds",
            estimatedCostUSD: Decimal(string: "0.00425")
        ))
        let rows = try await usage.fetchMultimodalRecords()
        #expect(rows.count == 1)
        #expect(rows[0].quantity == 42.5)
        #expect(rows[0].unitLabel == "seconds")
    }

    @Test("OllamaProvider dynamically inspects /api/show vision capability instead of assuming all variants support vision")
    func ollamaDynamicVisionCapabilityInspection() async throws {
        let http = MockHTTPClient(dataHandler: { req in
            switch req.url?.path {
            case "/api/tags":
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[{"name":"qwen3-vl:4b","size":3300000000},{"name":"qwen3:8b","size":5200000000}]}"#.utf8))
            case "/api/ps":
                return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"models":[]}"#.utf8))
            case "/api/show":
                let body = String(data: req.httpBody ?? Data(), encoding: .utf8) ?? ""
                if body.contains("qwen3-vl:4b") {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"capabilities":["completion","vision","tools"]}"#.utf8))
                } else {
                    return HTTPDataResponse(statusCode: 200, headers: [:], body: Data(#"{"capabilities":["completion","thinking"]}"#.utf8))
                }
            default:
                return HTTPDataResponse(statusCode: 404, headers: [:], body: Data())
            }
        })

        let provider = OllamaProvider(httpClient: http)
        let models = try await provider.fetchModels()
        let vl = models.first { $0.id.modelName == "qwen3-vl:4b" }
        let textOnly = models.first { $0.id.modelName == "qwen3:8b" }
        #expect(vl?.capabilities.inputModalities.contains(.vision) == true)
        #expect(vl?.category == .visionLanguage)
        #expect(textOnly?.capabilities.inputModalities.contains(.vision) == false)
        #expect(textOnly?.category == .language)
    }
}
