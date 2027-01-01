import Combine
import Foundation

/// One book being made.
struct Job: Identifiable {
    enum State: Equatable { case waiting, working, stopped, failed(String) }

    let id = UUID()
    let name: String
    var task = ""                   // what's being done, when it isn't captions
    let arguments: [String]         // what to pass to the script
    var input: Data?                // what to send on standard input
    var state = State.waiting
    var text = "Waiting"
    var fraction: Double?           // nil while there's nothing to measure
}

/// A finished audio and caption pair in the output folder.
struct FinishedBook: Identifiable, Equatable {
    var id: URL { audio }
    let audio: URL
    let captions: URL
    let index: URL?
    let made: Date
    let bytes: Int64

    var name: String { audio.deletingPathExtension().lastPathComponent }
    var files: [URL] { [audio, captions] + (index.map { [$0] } ?? []) }
}

/// Runs the caption script on one book at a time. Everything here runs on the main thread.
final class Queue: ObservableObject, @unchecked Sendable {
    @Published private(set) var jobs: [Job] = []
    @Published private(set) var finished: [FinishedBook] = []

    let output: URL
    private let script: URL
    private var process: Process?
    private var awake: NSObjectProtocol?

    /// The defaults are what the app uses. Tests pass their own.
    init(script: URL? = nil, output: URL? = nil) {
        self.script = script ?? Bundle.main.url(forResource: "make_captions", withExtension: "sh")
            ?? URL(fileURLWithPath: "/missing")
        self.output = output ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("My Place Books")
        findFinished()
    }

    // MARK: Adding and removing

    /// Each file or folder becomes its own book, unless they're joined under one name.
    func add(_ sources: [URL], joinedAs name: String?, language: String, fast: Bool) {
        var options = ["--json", "--out", output.path, "--language", language]
        if fast && language == "en" { options.append("--fast") }
        if let name {
            jobs.append(Job(name: name, arguments: options + ["--join=\(name)", "--"] + sources.map(\.path)))
        } else {
            for source in sources {
                let title = source.hasDirectoryPath
                    ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent
                jobs.append(Job(name: title, arguments: options + ["--", source.path]))
            }
        }
        startNext()
    }

    /// Reads the book's captions with a language model to find its chapters and scenes.
    func makeIndex(of book: FinishedBook, with model: ModelChoice, key: String?) {
        jobs.append(Job(name: book.name, task: "Index with \(model.name)",
                        arguments: ["--index", "--json", "--", book.captions.path],
                        input: model.scriptInput(key: key)))
        startNext()
    }

    /// Stops a job if it's running. Finished parts are kept, so Resume carries on from there.
    func stop(_ id: Job.ID) {
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        update(id) { $0.state = .stopped; $0.text = "Stopped"; $0.fraction = nil }
        if job.state == .working { process?.terminate() }
    }

    func resume(_ id: Job.ID) {
        update(id) { $0.state = .waiting; $0.text = "Waiting" }
        startNext()
    }

    func remove(_ id: Job.ID) { jobs.removeAll { $0.id == id && $0.state != .working } }

    func stopAll() { process?.terminate() }

    var isWorking: Bool { process != nil }

    // MARK: Running

    private func startNext() {
        guard process == nil, let job = jobs.first(where: { $0.state == .waiting }) else { return }
        let id = job.id
        update(id) { $0.state = .working; $0.text = "Starting..." }

        let run = Process()
        run.executableURL = URL(fileURLWithPath: "/bin/bash")
        run.arguments = [script.path] + job.arguments
        var environment = ProcessInfo.processInfo.environment
        environment["MYBOOKPLAYER_APP"] = "1"
        environment["PYTHONUNBUFFERED"] = "1"
        environment["PYTHONDONTWRITEBYTECODE"] = "1"    // the script lives inside the app, so leave no files there
        run.environment = environment
        let output = Pipe(), errors = Pipe()
        let input = job.input.map { _ in Pipe() }
        run.standardInput = input ?? FileHandle.nullDevice
        if let input, let data = job.input {
            // Small enough to fit in the pipe, so this doesn't wait.
            try? input.fileHandleForWriting.write(contentsOf: data)
            try? input.fileHandleForWriting.close()
        }
        run.standardOutput = output
        run.standardError = errors

        do { try run.run() } catch {
            update(id) { $0.state = .failed("Couldn't start: \(error.localizedDescription)"); $0.text = "" }
            startNext()
            return
        }
        process = run
        awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled],
                                                      reason: "Making captions or an index")

        let reading = DispatchGroup()
        let problems = Tail()
        reading.enter()
        DispatchQueue.global().async {
            Queue.readLines(output.fileHandleForReading) { line in
                DispatchQueue.main.async { self.heard(line, from: id) }
            }
            reading.leave()
        }
        reading.enter()
        DispatchQueue.global().async {
            Queue.readLines(errors.fileHandleForReading) { problems.keep($0) }
            reading.leave()
        }
        // Once both streams have closed, everything the script said has been handled.
        reading.notify(queue: .global()) {
            run.waitUntilExit()
            let code = run.terminationStatus
            DispatchQueue.main.async { self.ended(id, code: code, problems: problems.text) }
        }
    }

    private static func readLines(_ handle: FileHandle, _ use: (String) -> Void) {
        var waiting = Data()
        while true {
            let chunk = handle.availableData        // waits; empty means the stream has closed
            if chunk.isEmpty { break }
            waiting.append(chunk)
            while let end = waiting.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                use(String(decoding: waiting[waiting.startIndex..<end], as: UTF8.self))
                waiting = Data(waiting[(end + 1)...])
            }
        }
        if !waiting.isEmpty { use(String(decoding: waiting, as: UTF8.self)) }
    }

    private struct Message: Decodable {
        let event: String
        let text: String
        var done: Double?
        var total: Double?
        var left: Double?
    }

    private func heard(_ line: String, from id: Job.ID) {
        guard jobs.first(where: { $0.id == id })?.state == .working else { return }
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else {
            // Plain text only comes from first-time setup.
            let plain = line.trimmingCharacters(in: .whitespaces)
            if !plain.isEmpty { update(id) { $0.text = plain; $0.fraction = nil } }
            return
        }
        update(id) { job in
            switch message.event {
            case "captions":
                let done = message.done ?? 0, total = message.total ?? 0
                if let left = message.left, total > 0 {
                    job.fraction = min(done / total, 1)
                    job.text = "\(Int(100 * min(done / total, 1)))% done, \(Queue.roughly(left)) left"
                } else {
                    job.fraction = nil
                    job.text = "Loading the speech model. The first time, this downloads 1.6 GB."
                }
            case "index":
                let done = message.done ?? 0, total = message.total ?? 0
                job.fraction = done > 0 && total > 0 ? done / total : nil
                job.text = message.text
            case "error":
                job.state = .failed(message.text)
                job.text = ""
            default:
                job.fraction = nil
                job.text = message.text
            }
        }
    }

    private func ended(_ id: Job.ID, code: Int32, problems: String) {
        process = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        if jobs.first(where: { $0.id == id })?.state == .working {
            if code == 0 {
                jobs.removeAll { $0.id == id }      // it now shows under Finished
            } else {
                update(id) { $0.state = .failed("Something went wrong.\n" + problems); $0.text = "" }
            }
        }
        findFinished()
        startNext()
    }

    private func update(_ id: Job.ID, _ change: (inout Job) -> Void) {
        if let i = jobs.firstIndex(where: { $0.id == id }) { change(&jobs[i]) }
    }

    static func roughly(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes <= 1 { return "about a minute" }
        if minutes < 60 { return "about \(minutes) min" }
        return "about \(minutes / 60) h \(minutes % 60) min"
    }

    // MARK: Finished books

    func findFinished() {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: output, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: .skipsHiddenFiles)) ?? []
        let found: [FinishedBook] = files.compactMap { audio in
            guard audio.pathExtension.lowercased() == "m4b" else { return nil }
            let captions = audio.deletingPathExtension().appendingPathExtension("srt")
            guard FileManager.default.fileExists(atPath: captions.path) else { return nil }
            let made = (try? captions.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            let size = (try? audio.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            let index = audio.deletingPathExtension().appendingPathExtension("bookindex")
            return FinishedBook(audio: audio, captions: captions,
                                index: FileManager.default.fileExists(atPath: index.path) ? index : nil, made: made ?? .distantPast, bytes: Int64(size ?? 0))
        }
        .sorted { $0.made > $1.made }
        if found != finished { finished = found }
    }

    // MARK: Indexes

    /// Every index made for a book, one per model, oldest first.
    func indexes(for book: FinishedBook) -> [IndexRun] {
        let files = (try? FileManager.default.contentsOfDirectory(at: workFolder(book), includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("index-") && $0.pathExtension == "json" }
            .compactMap(Queue.readIndex)
            .sorted { ($0.made, $0.id) < ($1.made, $1.id) }
    }

    func chosenIndex(for book: FinishedBook) -> IndexRun? { book.index.flatMap(Queue.readIndex) }

    /// Makes this the index that's shared with the iPhone.
    func use(_ run: IndexRun, for book: FinishedBook) {
        let files = (try? FileManager.default.contentsOfDirectory(at: workFolder(book), includingPropertiesForKeys: nil)) ?? []
        guard let source = files.first(where: { $0.pathExtension == "json" && $0.lastPathComponent.hasPrefix("index-")
                                                && Queue.readIndex($0)?.id == run.id }),
              let data = try? Data(contentsOf: source) else { return }
        try? data.write(to: book.audio.deletingPathExtension().appendingPathExtension("bookindex"), options: .atomic)
        objectWillChange.send()
        findFinished()
    }

    private func workFolder(_ book: FinishedBook) -> URL {
        output.appendingPathComponent(".work").appendingPathComponent(book.name)
    }

    private static func readIndex(_ file: URL) -> IndexRun? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(IndexRun.self, from: data)
    }

    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
            : String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The last few lines of error output, for explaining a failure.
private final class Tail: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func keep(_ line: String) {
        let line = line.trimmingCharacters(in: .whitespaces)
        if line.isEmpty { return }
        lock.lock()
        defer { lock.unlock() }
        lines.append(line)
        if lines.count > 6 { lines.removeFirst() }
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}
