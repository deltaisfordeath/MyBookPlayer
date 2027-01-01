import AVFoundation
import Combine
import Foundation

/// Plays a finished book in the preview window. Everything here runs on the main thread.
final class PreviewPlayer: ObservableObject, @unchecked Sendable {
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var isPlaying = false
    @Published private(set) var captions: Captions?
    @Published private(set) var problem: String?

    private let player = AVPlayer()
    private var observer: Any?
    private var seeksInFlight = 0
    private var opened: URL?

    init() {
        player.actionAtItemEnd = .pause
        let tick = CMTime(seconds: 0.2, preferredTimescale: 600)
        observer = player.addPeriodicTimeObserver(forInterval: tick, queue: .main) { [weak self] now in
            guard let self, self.seeksInFlight == 0, now.seconds.isFinite else { return }
            self.time = now.seconds
            if self.isPlaying, self.duration > 0, now.seconds >= self.duration - 0.3 { self.isPlaying = false }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
    }

    func open(audio: URL, captionFile: URL) {
        if opened == audio { return }
        opened = audio
        DispatchQueue.global(qos: .userInitiated).async {
            let text = (try? Data(contentsOf: captionFile)).map { String(decoding: $0, as: UTF8.self) }
            let loaded = text.map { Captions(fileText: $0) }
            DispatchQueue.main.async {
                self.captions = loaded
                if loaded?.cues.isEmpty != false { self.problem = "The caption file couldn't be read." }
            }
        }
        // The same precise timing the iPhone app uses, so what lines up here lines up there.
        let asset = AVURLAsset(url: audio, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        Task {
            let length = try? await asset.load(.duration).seconds
            DispatchQueue.main.async {
                if let length, length.isFinite, length > 0 {
                    self.duration = length
                } else {
                    self.problem = "The audio file couldn't be opened."
                }
            }
        }
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        if duration > 0, time >= duration - 0.3 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func play(from start: Double) {
        seek(to: start)
        play()
    }

    func seek(to target: Double) {
        let target = max(0, duration > 0 ? min(target, duration) : target)
        time = target
        seeksInFlight += 1
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.seeksInFlight -= 1 }
        }
    }
}
