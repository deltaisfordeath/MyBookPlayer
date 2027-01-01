import Combine
import Foundation

struct Book: Identifiable, Hashable {
    let id: String              // path inside the app's Documents folder
    let audio: URL
    let captions: URL?
    var index: URL? = nil

    var title: String { audio.deletingPathExtension().lastPathComponent }
}

/// One stretch of listening. These make up the "Where I've been" list.
struct Stretch: Codable, Identifiable {
    var id = UUID()
    var began: Date
    var ended: Date
    var from: Double
    var to: Double
    var sleepTimerAt: Double?       // where a sleep timer was set; optional so older saves still load
}

struct Progress: Codable {
    var position = 0.0
    var duration = 0.0
    var rate: Float = 1
    var history: [Stretch] = []     // newest first

    /// The furthest point you've actually listened to, leaving out places you only skimmed past.
    var reached: Double { history.map { max($0.from, $0.to) }.max() ?? 0 }
}

final class Library: ObservableObject {
    @Published private(set) var books: [Book] = []
    @Published private(set) var progress: [String: Progress] = [:]
    @Published private(set) var isImporting = false
    @Published var message: String?

    static let audioTypes: Set<String> = ["m4b", "m4a", "mp3", "aac", "wav", "flac", "aif", "aiff"]
    static let captionTypes: Set<String> = ["srt", "vtt"]
    static let indexType = "bookindex"

    private let documents: URL
    private let progressFile: URL

    init() {
        let files = FileManager.default
        documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? files.createDirectory(at: support, withIntermediateDirectories: true)
        progressFile = support.appendingPathComponent("progress.json")
        if let data = try? Data(contentsOf: progressFile),
           let saved = try? JSONDecoder().decode([String: Progress].self, from: data) {
            progress = saved
        }
        rescan()
    }

    // MARK: Books

    func rescan() {
        let all = (FileManager.default.enumerator(at: documents, includingPropertiesForKeys: nil,
                                                  options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? []
        let inbox = documents.appendingPathComponent("Inbox").path + "/"
        let files = all.map { $0.resolvingSymlinksInPath() }.filter { !$0.path.hasPrefix(inbox) }

        var captionFiles: [String: URL] = [:]
        for url in files where Library.captionTypes.contains(url.pathExtension.lowercased()) {
            captionFiles[Library.pairingKey(url)] = url
        }
        var indexFiles: [String: URL] = [:]
        for url in files where url.pathExtension.lowercased() == Library.indexType {
            indexFiles[Library.pairingKey(url)] = url
        }
        books = files
            .filter { Library.audioTypes.contains($0.pathExtension.lowercased()) }
            .map { url in
                Book(id: String(url.path.dropFirst(documents.path.count + 1)),
                     audio: url,
                     captions: captionFiles[Library.pairingKey(url)],
                     index: indexFiles[Library.pairingKey(url)])
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// An audio file, its captions and its index belong together when everything but the extension matches.
    private static func pairingKey(_ url: URL) -> String {
        url.deletingPathExtension().path.lowercased()
    }

    func importFiles(_ urls: [URL]) {
        let known = Library.audioTypes.union(Library.captionTypes).union([Library.indexType])
        let wanted = urls.filter { known.contains($0.pathExtension.lowercased()) }
        guard !wanted.isEmpty else {
            message = "Choose a book's audio file and its .srt caption file."
            return
        }
        isImporting = true
        let documents = self.documents
        // Books can be hundreds of megabytes, so copy away from the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            var problems: [String] = []
            for url in wanted {
                do {
                    try Library.copyIn(url, to: documents)
                } catch {
                    problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }
            DispatchQueue.main.async {
                self.isImporting = false
                self.rescan()
                if !problems.isEmpty { self.message = problems.joined(separator: "\n") }
            }
        }
    }

    private static func copyIn(_ source: URL, to documents: URL) throws {
        let files = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let real = source.resolvingSymlinksInPath()
        let inInbox = real.path.hasPrefix(documents.appendingPathComponent("Inbox").path + "/")
        if real.path.hasPrefix(documents.path + "/") && !inInbox { return }    // already here

        // Copy under a hidden name first, so a failed copy never replaces a good file.
        let partial = documents.appendingPathComponent(".import-\(UUID().uuidString)")
        defer { try? files.removeItem(at: partial) }
        try files.copyItem(at: source, to: partial)
        let target = documents.appendingPathComponent(source.lastPathComponent)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.moveItem(at: partial, to: target)
        if inInbox { try? files.removeItem(at: source) }
    }

    func delete(_ book: Book) {
        do {
            try FileManager.default.removeItem(at: book.audio)
            for extra in [book.captions, book.index] {
                if let extra { try? FileManager.default.removeItem(at: extra) }
            }
            progress[book.id] = nil
            writeProgress()
        } catch {
            message = error.localizedDescription
        }
        rescan()
    }

    // MARK: Progress

    func update(_ id: String, _ change: (inout Progress) -> Void) {
        var item = progress[id] ?? Progress()
        change(&item)
        progress[id] = item
        writeProgress()
    }

    private func writeProgress() {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        try? data.write(to: progressFile, options: .atomic)
    }
}
