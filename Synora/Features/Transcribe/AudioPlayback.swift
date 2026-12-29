import AVFoundation
import Foundation
import Observation

/// Plays the imported file and reports its position, so the transcript can follow along.
@MainActor
@Observable
final class AudioPlayback {
    private(set) var isPlaying = false
    private(set) var position: Double = 0

    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var ticker: Task<Void, Never>?

    func play(_ url: URL, from start: Double? = nil) throws {
        let player = try player ?? AVAudioPlayer(contentsOf: url)
        self.player = player
        player.currentTime = min(max(0, start ?? position), player.duration)
        guard player.play() else { return }
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                guard player.isPlaying else {
                    // The file ended. Start from the beginning next time.
                    self.isPlaying = false
                    self.position = 0
                    return
                }
                self.position = player.currentTime
            }
        }
    }

    func pause() {
        ticker?.cancel()
        ticker = nil
        guard let player, isPlaying else { return }
        position = player.currentTime
        player.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        position = max(0, seconds)
        player?.currentTime = position
    }

    /// Releases the file and the audio device.
    func unload() {
        pause()
        player?.stop()
        player = nil
        position = 0
    }
}
