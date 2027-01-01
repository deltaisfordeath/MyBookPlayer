import AVFoundation
import Combine
import Foundation
import MediaPlayer

struct Chapter: Identifiable, Equatable {
    let id: Int
    let title: String
    let start: Double
}

/// Plays one book at a time. Everything here runs on the main thread,
/// which is why it's safe to mark as @unchecked Sendable.
final class PlayerModel: ObservableObject, @unchecked Sendable {
    @Published private(set) var book: Book?
    @Published private(set) var captions: Captions? { didSet { layOutText() } }
    @Published private(set) var chapters: [Chapter] = [] { didSet { layOutText() } }      // marked in the audio file
    @Published private(set) var index: BookIndex? { didSet { layOutText() } }
    /// The captions as paragraphs, with breaks at chapters and scenes.
    @Published private(set) var text: ReadingText?
    @Published private(set) var isPlaying = false
    @Published private(set) var time = 0.0
    @Published private(set) var duration = 0.0
    @Published private(set) var rate: Float = 1
    @Published private(set) var problem: String?
    /// Where your finger is while scrubbing. The audio only moves when you let go.
    @Published private(set) var scrubTime: Double?
    /// Where you were before the last big jump.
    @Published private(set) var returnTime: Double?
    @Published private(set) var sleepTimer: SleepTimer?

    var shownTime: Double { scrubTime ?? time }

    static let speeds: [Float] = [0.8, 1, 1.1, 1.2, 1.25, 1.3, 1.5, 1.75, 2, 2.5]

    private let library: Library
    private let player = AVPlayer()
    private var seeksInFlight = 0
    private var isReady = false             // AVPlayer can't seek until the file is open
    private var statusWatch: NSKeyValueObservation?
    private var stretch: Stretch?
    private var lastSave = Date.distantPast
    private var lastTick: Date?
    private var textVersion = 0
    private var pausedAt: Date?
    var currentDate: () -> Date = { Date() }        // replaced in tests
    private var observers: [Any] = []
    private var resumeAfterInterruption = false

    init(library: Library) {
        self.library = library
        player.actionAtItemEnd = .pause
        let tick = CMTime(seconds: 0.25, preferredTimescale: 600)
        observers.append(player.addPeriodicTimeObserver(forInterval: tick, queue: .main) { [weak self] now in
            self?.tick(now.seconds)
        })
        watchSystem()
        setUpRemoteControls()
    }

    // MARK: Opening a book

    func open(_ book: Book) {
        if self.book == book { return }
        pause()
        sleepTimer = nil
        self.book = book
        let saved = library.progress[book.id] ?? Progress()
        time = saved.position
        duration = saved.duration
        rate = saved.rate
        captions = nil
        chapters = []
        index = nil
        scrubTime = nil
        returnTime = nil
        problem = nil

        isReady = false
        statusWatch = nil
        player.replaceCurrentItem(with: nil)
        player.defaultRate = rate
        if book.isJoined {
            openJoined(book)
        } else if let part = book.parts.first {
            // Precise timing matters: MP3s can otherwise drift away from their captions.
            let asset = AVURLAsset(url: part.audio, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            use(asset)
            loadText(for: book, starts: [0])
            loadDetails(of: asset, for: book)
        }
    }

    private func openJoined(_ book: Book) {
        Task {
            do {
                let joined = try await JoinedAudio.make(from: book.parts.map { ($0.audio, $0.name) })
                DispatchQueue.main.async {
                    guard self.book == book else { return }
                    self.duration = joined.duration
                    self.library.update(book.id) { $0.duration = joined.duration }
                    self.chapters = zip(joined.titles, joined.starts).enumerated().map {
                        Chapter(id: $0.offset, title: $0.element.0, start: $0.element.1)
                    }
                    self.use(joined.asset)
                    self.loadText(for: book, starts: joined.starts)
                    self.updateNowPlaying()
                }
            } catch {
                let reason = error.localizedDescription
                DispatchQueue.main.async {
                    guard self.book == book else { return }
                    self.pause()
                    self.problem = "This book couldn't be opened. \(reason)"
                }
            }
        }
    }

    private func use(_ asset: AVAsset) {
        let item = AVPlayerItem(asset: asset)
        item.audioTimePitchAlgorithm = .timeDomain      // keeps voices natural at other speeds
        player.replaceCurrentItem(with: item)
        player.defaultRate = rate
        statusWatch = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            DispatchQueue.main.async { self?.statusChanged(item) }
        }
    }

    private func statusChanged(_ item: AVPlayerItem) {
        guard item === player.currentItem else { return }
        if item.status == .readyToPlay, !isReady {
            isReady = true
            seek(to: time)                      // the saved place, or wherever you moved to meanwhile
            if isPlaying { player.play() }
        } else if item.status == .failed {
            problem = "This file couldn't be played. \(item.error?.localizedDescription ?? "")"
            pause()
        }
    }

    /// Loads the captions and index of every file in the book, lined up with where each file starts.
    private func loadText(for book: Book, starts: [Double]) {
        DispatchQueue.global(qos: .userInitiated).async {
            var texts: [(captions: Captions, start: Double)] = []
            var indexes: [(index: BookIndex, start: Double)] = []
            for (part, start) in zip(book.parts, starts) {
                if let url = part.captions, let data = try? Data(contentsOf: url) {
                    texts.append((Captions(fileText: String(decoding: data, as: UTF8.self)), start))
                }
                if let url = part.index, let found = BookIndex.read(url) { indexes.append((found, start)) }
            }
            let captions = Captions(joining: texts)
            let index = indexes.isEmpty ? nil : BookIndex.joining(indexes)
            DispatchQueue.main.async {
                guard self.book == book else { return }
                self.captions = captions.cues.isEmpty ? nil : captions
                self.index = index
            }
        }
    }

    private func loadDetails(of asset: AVURLAsset, for book: Book) {
        Task {
            var length = 0.0
            var failure: String?
            var found: [Chapter] = []
            do {
                length = try await asset.load(.duration).seconds
                let languages = Locale.preferredLanguages + ["en", "und"]
                let groups = (try? await asset.loadChapterMetadataGroups(
                    bestMatchingPreferredLanguages: languages)) ?? []
                for (number, group) in groups.enumerated() {
                    let titles = AVMetadataItem.metadataItems(from: group.items,
                                                              filteredByIdentifier: .commonIdentifierTitle)
                    var title: String?
                    if let first = titles.first { title = try? await first.load(.stringValue) }
                    found.append(Chapter(id: number, title: title ?? "Chapter \(number + 1)",
                                         start: group.timeRange.start.seconds))
                }
            } catch {
                failure = "This file couldn't be opened. \(error.localizedDescription)"
            }
            let (finalLength, finalFailure, finalChapters) = (length, failure, found)
            DispatchQueue.main.async {
                guard self.book == book else { return }
                self.problem = finalFailure
                self.chapters = finalChapters
                if finalLength.isFinite, finalLength > 0 {
                    self.duration = finalLength
                    self.library.update(book.id) { $0.duration = finalLength }
                }
                self.updateNowPlaying()
            }
        }
    }

    /// Call before deleting or regrouping a book's files.
    func close(_ book: Book) {
        guard self.book?.id == book.id else { return }
        pause()
        sleepTimer = nil
        isReady = false
        statusWatch = nil
        player.replaceCurrentItem(with: nil)
        self.book = nil
        captions = nil
        chapters = []
        index = nil
        time = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Playing

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard book != nil, !isPlaying else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
        } catch {
            problem = "Couldn't start audio. \(error.localizedDescription)"
            return
        }
        // A timer left over from last night shouldn't stop the book this morning.
        if let pausedAt, currentDate().timeIntervalSince(pausedAt) > 10 * 60 { sleepTimer = nil }
        lastTick = nil
        if duration > 0, time >= duration - 1 { seek(to: 0) }
        if isReady { player.play() }        // plays at defaultRate
        isPlaying = true
        beginStretch()
        updateNowPlaying()
    }

    func pause() {
        guard isPlaying else { return }
        player.pause()
        player.volume = 1       // in case a sleep timer was fading it out
        isPlaying = false
        pausedAt = currentDate()
        saveProgress()
        updateNowPlaying()
    }

    func setRate(_ newRate: Float) {
        rate = newRate
        player.defaultRate = newRate
        if var timer = sleepTimer, timer.length == .endOfChapter {
            timer.chapterEnds(in: timeToChapterEnd)
            sleepTimer = timer
        }
        if isPlaying, isReady { player.rate = newRate }
        if let book { library.update(book.id) { $0.rate = newRate } }
        updateNowPlaying()
    }

    /// Small skips. These count as the same stretch of listening.
    func skip(_ seconds: Double) {
        seek(to: time + seconds)
        saveProgress()
        updateNowPlaying()
    }

    /// Big moves. These are remembered, so you can always get back.
    func jump(to target: Double) {
        guard book != nil else { return }
        let before = time
        saveProgress()
        stretch = nil
        seek(to: target)
        if abs(before - time) > 10 { returnTime = before }
        if isPlaying { beginStretch() }
        saveProgress()
        updateNowPlaying()
    }

    /// Tapping a line of text goes there and starts reading.
    func play(from target: Double) {
        jump(to: target)
        play()
    }

    func goBack() {
        if let returnTime { jump(to: returnTime) }
    }

    // MARK: Sleep timer

    func setSleepTimer(_ length: SleepTimer.Length) {
        guard book != nil else { return }
        switch length {
        case .minutes(let minutes): sleepTimer = SleepTimer(minutes: minutes)
        case .endOfChapter: sleepTimer = SleepTimer(untilChapterEnd: timeToChapterEnd)
        }
        player.volume = 1
        lastTick = nil
        pausedAt = nil              // it starts counting whenever you next press play
        stretch?.sleepTimerAt = time
        if isPlaying { saveProgress() }
    }

    func cancelSleepTimer() {
        sleepTimer = nil
        player.volume = 1
    }

    /// Seconds of listening until the current chapter ends, at the current speed.
    private var timeToChapterEnd: Double {
        let end = knownChapters.first { $0.start > time + 1 }?.start ?? duration
        return max(0, end - time) / Double(rate)
    }

    private func countDown() {
        let now = currentDate()
        // Ignore long gaps, which mean the audio wasn't really playing.
        let passed = lastTick.map { min(max(0, now.timeIntervalSince($0)), 2) } ?? 0
        lastTick = now
        guard var timer = sleepTimer else { return }
        timer.listened(for: passed)
        sleepTimer = timer
        player.volume = timer.volume
        guard timer.isOver else { return }
        pause()
        // Go back over the part that was too quiet to hear.
        if timer.length != .endOfChapter { seek(to: time - timer.fadeLength) }
        sleepTimer = nil
        saveProgress()
        updateNowPlaying()
    }

    func addBookmark() {
        if let book { library.addBookmark(to: book.id, at: time) }
    }

    // MARK: Scrubbing

    func scrub(to target: Double) { scrubTime = clamp(target) }

    func endScrub() {
        guard let target = scrubTime else { return }
        jump(to: target)
        scrubTime = nil
    }

    func cancelScrub() { scrubTime = nil }

    // MARK: Text

    /// Runs again whenever the captions, chapters or index arrive, since they load separately.
    private func layOutText() {
        textVersion += 1
        let version = textVersion
        guard let captions else {
            text = nil
            return
        }
        let scenes = (index?.entries ?? []).filter { !$0.isChapter }
        let openings = (knownChapters.map { (start: $0.start, opening: ReadingText.Opening.chapter($0.title)) }
                        + scenes.map { (start: $0.start, opening: ReadingText.Opening.scene) })
            .sorted { $0.start < $1.start }
        DispatchQueue.global(qos: .userInitiated).async {
            let laidOut = ReadingText(cues: captions.cues, openings: openings)
            DispatchQueue.main.async {
                if self.textVersion == version { self.text = laidOut }
            }
        }
    }

    // MARK: Chapters

    /// Chapters from the audio file, or from the index if the file has none.
    var knownChapters: [Chapter] {
        if !chapters.isEmpty { return chapters }
        return (index?.entries ?? []).filter(\.isChapter).enumerated().map {
            Chapter(id: $0.offset, title: $0.element.title, start: $0.element.start)
        }
    }

    func chapter(at moment: Double) -> Chapter? {
        knownChapters.last { $0.start <= moment + 0.5 }
    }

    // MARK: Internals

    private func clamp(_ target: Double) -> Double {
        let end = duration > 0 ? duration : Double.greatestFiniteMagnitude
        return min(max(0, target), end)
    }

    private func seek(to target: Double) {
        let target = clamp(target)
        time = target
        defer {
            // A different spot means a different chapter end.
            if var timer = sleepTimer, timer.length == .endOfChapter {
                timer.chapterEnds(in: timeToChapterEnd)
                sleepTimer = timer
            }
        }
        guard isReady else { return }
        seeksInFlight += 1
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.seeksInFlight -= 1 }
        }
    }

    private func tick(_ now: Double) {
        // Ignore reports of the old position while a seek is still on its way.
        guard isPlaying, isReady, seeksInFlight == 0, now.isFinite else { return }
        time = now
        countDown()
        guard isPlaying else { return }     // the sleep timer may just have stopped it
        if Date().timeIntervalSince(lastSave) > 10 {
            saveProgress()
            updateNowPlaying()
        }
    }

    private func beginStretch() {
        guard let book else { return }
        let now = Date()
        // Pausing briefly and carrying on is still the same stretch.
        if let last = library.progress[book.id]?.history.first,
           abs(last.to - time) < 5, now.timeIntervalSince(last.ended) < 15 * 60 {
            stretch = last
        } else {
            stretch = Stretch(began: now, ended: now, from: time, to: time)
        }
        if sleepTimer != nil, stretch?.sleepTimerAt == nil { stretch?.sleepTimerAt = time }
    }

    func saveProgress() {
        guard let book else { return }
        lastSave = Date()
        if var current = stretch {
            current.to = time
            current.ended = Date()
            stretch = current
        }
        let position = time, current = stretch
        library.update(book.id) { saved in
            saved.position = position
            // Leave out stretches too short to be real listening.
            if let current, current.to - current.from > 20 || saved.history.contains(where: { $0.id == current.id }) {
                saved.history.removeAll { $0.id == current.id }
                saved.history.insert(current, at: 0)
                if saved.history.count > 100 { saved.history.removeLast(saved.history.count - 100) }
            }
        }
        if !isPlaying { stretch = nil }
    }

    private func watchSystem() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                self.resumeAfterInterruption = self.isPlaying
                self.pause()
            } else {
                let options = AVAudioSession.InterruptionOptions(
                    rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                if self.resumeAfterInterruption, options.contains(.shouldResume) { self.play() }
                self.resumeAfterInterruption = false
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { [weak self] note in
            // Headphones unplugged or AirPods taken out.
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            if AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable { self?.pause() }
        })
        observers.append(center.addObserver(forName: Notification.Name.AVPlayerItemDidPlayToEndTime,
                                            object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            if self.duration > 0 { self.time = self.duration }
            self.pause()
            self.sleepTimer = nil
        })
    }

    private func setUpRemoteControls() {
        let remote = MPRemoteCommandCenter.shared()
        func handle(_ command: MPRemoteCommand, _ action: @escaping (PlayerModel, MPRemoteCommandEvent) -> Void) {
            command.addTarget { [weak self] event in
                DispatchQueue.main.async { if let self { action(self, event) } }
                return .success
            }
        }
        handle(remote.playCommand) { model, _ in model.play() }
        handle(remote.pauseCommand) { model, _ in model.pause() }
        handle(remote.togglePlayPauseCommand) { model, _ in model.toggle() }
        remote.skipBackwardCommand.preferredIntervals = [15]
        handle(remote.skipBackwardCommand) { model, _ in model.skip(-15) }
        remote.skipForwardCommand.preferredIntervals = [30]
        handle(remote.skipForwardCommand) { model, _ in model.skip(30) }
        handle(remote.changePlaybackPositionCommand) { model, event in
            if let event = event as? MPChangePlaybackPositionCommandEvent { model.jump(to: event.positionTime) }
        }
    }

    private func updateNowPlaying() {
        guard let book else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: book.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: time,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(rate) : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: Double(rate),
        ]
        if let chapter = chapter(at: time) { info[MPMediaItemPropertyArtist] = chapter.title }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
