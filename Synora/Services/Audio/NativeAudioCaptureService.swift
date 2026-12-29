@preconcurrency import AVFoundation
import Foundation
import Observation

/// Abstraction over macOS microphone authorization for deterministic unit tests (ADR-0028).
public protocol MicrophoneAuthorizing: Sendable {
    func currentStatus() -> MicrophonePermissionStatus
    func requestAccess() async -> Bool
}

public struct SystemMicrophoneAuthorizer: MicrophoneAuthorizing, Sendable {
    public init() {}

    public func currentStatus() -> MicrophonePermissionStatus {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: .notDetermined
        case .authorized: .authorized
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .denied
        }
    }

    public func requestAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }
}

public enum AudioCaptureError: LocalizedError, Equatable, Sendable {
    case permissionDenied
    case noInputDeviceAvailable
    case alreadyRecording
    case notRecording
    case bufferLimitExceeded(maxSeconds: Double)
    case engineStartFailed(String)
    case audioFormatError(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied:
            "Microphone access was denied. Enable Synora under System Settings → Privacy & Security → Microphone."
        case .noInputDeviceAvailable:
            "No audio input device was detected."
        case .alreadyRecording:
            "A recording session is already active."
        case .notRecording:
            "No active recording session to stop."
        case .bufferLimitExceeded(let sec):
            "Recording stopped after \(SynoraFormatter.clock(sec)), the longest allowed."
        case .engineStartFailed(let detail):
            "Failed to start macOS audio capture engine: \(detail)"
        case .audioFormatError(let detail):
            "Audio format conversion failed: \(detail)"
        }
    }
}

/// Native macOS microphone capture using `AVAudioEngine` with 16 kHz mono PCM WAV conversion,
/// live RMS level metering, bounded recording duration, and strict cleanup (ADR-0028 & ADR-0037).
/// NEVER activates in the background and NEVER retains raw audio permanently unless explicitly exported.
@MainActor
@Observable
public final class NativeAudioCaptureService {
    public let maxRecordingDurationSeconds: Double
    private let authorizer: any MicrophoneAuthorizing

    public var permissionStatus: MicrophonePermissionStatus
    public var state: AudioCaptureState = .idle
    public var availableInputDevices: [AudioInputDevice] = []
    public var selectedDeviceID: String?
    public var currentInputLevel: Float = 0.0
    public var elapsedSeconds: Double = 0.0

    public var onAudioLevelSample: (@Sendable (Float, Date) -> Void)?

    private var audioEngine: AVAudioEngine?
    private var outputFile: AVAudioFile?
    private var currentTempURL: URL?
    private var startedAt: Date?
    private var accumulatedPausedDuration: TimeInterval = 0
    private var pausedAt: Date?
    private var isPausedFlag = false
    private var meterTimerTask: Task<Void, Never>?
    private var routeObserver: NSObjectProtocol?
    private var onTimeLimit: (@MainActor () -> Void)?
    /// Tests set this to record to a file of their own, so they never open a microphone.
    @ObservationIgnored var fileInsteadOfMicrophone: (@MainActor () throws -> URL)?

    public init(
        maxRecordingDurationSeconds: Double = 300,
        authorizer: any MicrophoneAuthorizing = SystemMicrophoneAuthorizer()
    ) {
        self.maxRecordingDurationSeconds = max(10, maxRecordingDurationSeconds)
        self.authorizer = authorizer
        self.permissionStatus = authorizer.currentStatus()
        refreshInputDevices()
    }

    public func refreshPermissionStatus() {
        permissionStatus = authorizer.currentStatus()
    }

    public func requestPermissionIfNeeded() async -> Bool {
        refreshPermissionStatus()
        if permissionStatus == .authorized { return true }
        if permissionStatus == .denied || permissionStatus == .restricted { return false }
        state = .requestingPermission
        let granted = await authorizer.requestAccess()
        refreshPermissionStatus()
        if !granted {
            state = .failed(message: AudioCaptureError.permissionDenied.localizedDescription)
        } else {
            state = .idle
        }
        return granted
    }

    public func refreshInputDevices() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let defaultID = AVCaptureDevice.default(for: .audio)?.uniqueID
        availableInputDevices = discovery.devices.map { dev in
            AudioInputDevice(id: dev.uniqueID, name: dev.localizedName, isDefault: dev.uniqueID == defaultID)
        }
        if selectedDeviceID == nil {
            selectedDeviceID = defaultID ?? availableInputDevices.first?.id
        }
    }

    /// - Parameter onTimeLimit: Called while the recording is still open at the time limit. Call `stopRecording()`
    ///   in it, before it returns, to keep the audio. Otherwise the recording is cancelled and its file is deleted.
    public func startRecording(onTimeLimit: (@MainActor () -> Void)? = nil) async throws {
        guard !state.isRecording else { throw AudioCaptureError.alreadyRecording }
        let authorized = await requestPermissionIfNeeded()
        guard authorized else { throw AudioCaptureError.permissionDenied }
        if let fileInsteadOfMicrophone {
            beginSession(fileURL: try fileInsteadOfMicrophone(), onTimeLimit: onTimeLimit)
            return
        }

        let engine = AVAudioEngine()
        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.channelCount > 0, inputFormat.sampleRate > 0 else {
            throw AudioCaptureError.noInputDeviceAvailable
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: 16_000,
            channels: 1,
            interleaved: true
        ) else {
            throw AudioCaptureError.audioFormatError("Unable to create 16 kHz mono PCM format.")
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.audioFormatError("Unable to initialize AVAudioConverter from \(inputFormat.sampleRate) Hz.")
        }

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("synora-mic-\(UUID().uuidString).wav")
        let wavFile = try AVAudioFile(
            forWriting: tempURL,
            settings: targetFormat.settings,
            commonFormat: .pcmFormatInt16,
            interleaved: true
        )

        let writeLock = NSLock()
        let pauseBox = AtomicFlagBox()
        let levelBox = AtomicLevelBox()

        inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, _ in
            guard !pauseBox.value else { return }

            // Compute normalized RMS level for live waveform/VAD
            let rms = Self.computeRMS(buffer: buffer)
            levelBox.set(rms)

            // Convert input format to 16 kHz mono Int16 PCM WAV
            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let frameCap = AVAudioFrameCount(max(1, ceil(Double(buffer.frameLength) * ratio)))
            guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: frameCap) else { return }

            var error: NSError?
            let inputState = OneShotInputBox(buffer: buffer)
            let status = converter.convert(to: converted, error: &error) { _, outStatus in
                if let next = inputState.take() {
                    outStatus.pointee = .haveData
                    return next
                }
                outStatus.pointee = .noDataNow
                return nil
            }
            if status == .haveData || status == .endOfStream, converted.frameLength > 0 {
                writeLock.lock()
                try? wavFile.write(from: converted)
                writeLock.unlock()
            }
        }

        engine.prepare()
        do {
            try engine.start()
        } catch {
            inputNode.removeTap(onBus: 0)
            try? FileManager.default.removeItem(at: tempURL)
            state = .failed(message: error.localizedDescription)
            throw AudioCaptureError.engineStartFailed(error.localizedDescription)
        }

        self.audioEngine = engine
        self.outputFile = wavFile
        beginSession(fileURL: tempURL, onTimeLimit: onTimeLimit)

        // Monitor configuration/device disconnection cleanly
        routeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.state.isRecording else { return }
                self.cancelRecording()
                self.state = .failed(message: "Audio input device changed or disconnected during recording.")
            }
        }

        // Lightweight UI metering & bounded buffer watchdog (~10 Hz)
        meterTimerTask?.cancel()
        meterTimerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self else { break }
                pauseBox.value = self.isPausedFlag
                guard !self.isPausedFlag, let start = self.startedAt else { continue }
                let dur = max(0, Date().timeIntervalSince(start) - self.accumulatedPausedDuration)
                let lvl = levelBox.get()
                self.elapsedSeconds = dur
                self.currentInputLevel = lvl
                self.state = .recording(durationSeconds: dur, level: lvl)
                self.onAudioLevelSample?(lvl, Date())

                if dur >= self.maxRecordingDurationSeconds {
                    self.finishAtTimeLimit()
                    break
                }
            }
        }
    }

    private func beginSession(fileURL: URL, onTimeLimit: (@MainActor () -> Void)?) {
        currentTempURL = fileURL
        self.onTimeLimit = onTimeLimit
        startedAt = Date()
        accumulatedPausedDuration = 0
        pausedAt = nil
        isPausedFlag = false
        elapsedSeconds = 0
        currentInputLevel = 0
        state = .recording(durationSeconds: 0, level: 0)
    }

    /// Raw audio must never stay on disk (ADR-0037), so a recording nobody takes is deleted.
    func finishAtTimeLimit() {
        let file = currentTempURL
        onTimeLimit?()
        if let file, currentTempURL == file { cancelRecording() }
    }

    public func pauseRecording() {
        guard state.isRecording, !isPausedFlag else { return }
        isPausedFlag = true
        pausedAt = Date()
        state = .paused(durationSeconds: elapsedSeconds)
    }

    public func resumeRecording() {
        guard isPausedFlag, let p = pausedAt else { return }
        accumulatedPausedDuration += Date().timeIntervalSince(p)
        pausedAt = nil
        isPausedFlag = false
        state = .recording(durationSeconds: elapsedSeconds, level: currentInputLevel)
    }

    /// Stops recording, releases microphone hardware immediately, and returns the temporary 16 kHz mono WAV clip.
    public func stopRecording() throws -> RecordedAudioClip {
        guard let url = currentTempURL else {
            throw AudioCaptureError.notRecording
        }
        let duration = elapsedSeconds
        tearDownEngine(deleteTempFile: false)
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return RecordedAudioClip(
            fileURL: url,
            durationSeconds: max(0.1, duration),
            sampleRate: 16_000,
            channelCount: 1,
            byteCount: bytes
        )
    }

    /// Cancels recording immediately, releases microphone hardware, and deletes the temporary audio file.
    public func cancelRecording() {
        tearDownEngine(deleteTempFile: true)
    }

    /// Deletes a temporary clip once transcription completes so raw microphone audio is never retained by default.
    public nonisolated static func discardTemporaryClip(_ clip: RecordedAudioClip) {
        try? FileManager.default.removeItem(at: clip.fileURL)
    }

    private func tearDownEngine(deleteTempFile: Bool) {
        meterTimerTask?.cancel()
        meterTimerTask = nil
        if let observer = routeObserver {
            NotificationCenter.default.removeObserver(observer)
            routeObserver = nil
        }
        if let engine = audioEngine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            audioEngine = nil
        }
        outputFile = nil
        if deleteTempFile, let url = currentTempURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentTempURL = nil
        onTimeLimit = nil
        startedAt = nil
        pausedAt = nil
        isPausedFlag = false
        currentInputLevel = 0
        state = .idle
    }

    public nonisolated static func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sumSquares: Float = 0
        for i in 0..<count {
            let sample = channelData[i]
            sumSquares += sample * sample
        }
        let rms = sqrt(sumSquares / Float(count))
        // Map RMS (~0.002...0.25) into a smooth 0...1 UI level
        return min(1.0, max(0.0, rms * 5.0))
    }
}

private final class AtomicFlagBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

private final class AtomicLevelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _level: Float = 0
    func set(_ val: Float) { lock.lock(); _level = val; lock.unlock() }
    func get() -> Float { lock.lock(); defer { lock.unlock() }; return _level }
}

private final class OneShotInputBox: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}
