import Combine
import Foundation

/// One audio file, with its captions and index if it has them.
struct BookPart: Identifiable, Hashable {
    let path: String            // inside the app's Documents folder
    let audio: URL
    let captions: URL?
    let index: URL?

    var id: String { path }
    var name: String { audio.deletingPathExtension().lastPathComponent }
    /// The folder it's in, or "" at the top level.
    var folder: String { (path as NSString).deletingLastPathComponent }
}

/// A book in the library: one file, or several played as one.
struct Book: Identifiable, Hashable {
    let id: String
    let title: String
    let parts: [BookPart]
    var missing = 0             // files that belong to it but aren't on the phone any more

    var isJoined: Bool { parts.count > 1 }
    var partsWithoutCaptions: Int { parts.filter { $0.captions == nil }.count }
    var hasCaptions: Bool { partsWithoutCaptions < parts.count }
}

/// Files the person has put together as one book. A folder of files becomes a book without needing one of these.
struct SavedGroup: Codable, Identifiable {
    var id: String
    var title: String
    var paths: [String]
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

/// A spot you chose to keep.
struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var time: Double
    var made = Date()
    var note = ""
}

struct Progress: Codable {
    var position = 0.0
    var duration = 0.0
    var rate: Float = 1
    var history: [Stretch] = []     // newest first
    private var bookmarks: [Bookmark]?      // optional so older saves still load

    /// In the order they come in the book.
    var marks: [Bookmark] {
        get { bookmarks ?? [] }
        set { bookmarks = newValue.sorted { $0.time < $1.time } }
    }

    init(position: Double = 0, duration: Double = 0, rate: Float = 1) {
        self.position = position
        self.duration = duration
        self.rate = rate
    }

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
    private let groupsFile: URL
    private var saved = Saved()
    private(set) var parts: [BookPart] = []

    init() {
        let files = FileManager.default
        documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0].resolvingSymlinksInPath()
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? files.createDirectory(at: support, withIntermediateDirectories: true)
        progressFile = support.appendingPathComponent("progress.json")
        groupsFile = support.appendingPathComponent("groups.json")
        if let data = try? Data(contentsOf: groupsFile),
           let found = try? JSONDecoder().decode(Saved.self, from: data) {
            saved = found
        }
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

        let audio = files.filter(Library.isAudio)
        let captions = Library.pair(audio, with: files.filter { Library.captionTypes.contains($0.pathExtension.lowercased()) })
        let indexes = Library.pair(audio, with: files.filter { $0.pathExtension.lowercased() == Library.indexType })
        parts = audio
            .map { url in
                BookPart(path: String(url.path.dropFirst(documents.path.count + 1)),
                         audio: url, captions: captions[url], index: indexes[url])
            }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        books = Library.arrange(parts, groups: saved.groups, splitFolders: saved.splitFolders)
    }

    /// Works out which files are which books: saved groups first, then folders, then single files.
    static func arrange(_ parts: [BookPart], groups: [SavedGroup], splitFolders: Set<String>) -> [Book] {
        let byPath = Dictionary(parts.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
        var used = Set<String>()
        var books: [Book] = []
        for group in groups {
            let present = group.paths.compactMap { byPath[$0] }.filter { used.insert($0.path).inserted }
            if !present.isEmpty {
                books.append(Book(id: group.id, title: group.title, parts: present,
                                  missing: group.paths.count - present.count))
            }
        }
        let rest = parts.filter { !used.contains($0.path) }
        for (folder, inside) in Dictionary(grouping: rest, by: \.folder) {
            if !folder.isEmpty, inside.count > 1, !splitFolders.contains(folder) {
                books.append(Book(id: folderID(folder), title: (folder as NSString).lastPathComponent, parts: inside))
            } else {
                books += inside.map { Book(id: $0.path, title: $0.name, parts: [$0]) }
            }
        }
        return books.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private static func folderID(_ folder: String) -> String { "folder:" + folder }

    /// Finds the captions or index that go with each audio file. Names should match exactly, but iOS adds " 2"
    /// to a file when it saves a second copy, so that's allowed for when it's clearly the same book.
    static func pair(_ audio: [URL], with extras: [URL]) -> [URL: URL] {
        func key(_ url: URL) -> String { url.deletingPathExtension().path.lowercased() }
        func withoutCopyNumber(_ key: String) -> String {
            key.replacingOccurrences(of: "( \\d+| ?\\(\\d+\\))$", with: "", options: .regularExpression)
        }
        let audioByKey = Dictionary(audio.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        let extraByKey = Dictionary(extras.map { (key($0), $0) }, uniquingKeysWith: { first, _ in first })
        var pairs: [URL: URL] = [:]
        for url in audio {
            let name = key(url)
            if let exact = extraByKey[name] {
                pairs[url] = exact
                continue
            }
            // "Book 2.m4b" with "Book.srt", unless there's also a different "Book.m4b" that owns it.
            let original = withoutCopyNumber(name)
            if original != name, let extra = extraByKey[original],
               audioByKey[original].map({ size($0) == size(url) }) ?? true {
                pairs[url] = extra
                continue
            }
            // "Book.m4b" with "Book 2.srt", unless there's a "Book 2.m4b" that owns it.
            pairs[url] = extraByKey
                .filter { $0.key != name && withoutCopyNumber($0.key) == name && audioByKey[$0.key] == nil }
                .max { $0.key < $1.key }?.value
        }
        return pairs
    }

    private static func size(_ url: URL) -> Int? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
    }

    static func isAudio(_ url: URL) -> Bool { audioTypes.contains(url.pathExtension.lowercased()) }

    static func isFolder(_ url: URL) -> Bool {
        if url.hasDirectoryPath { return true }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    /// Copies files and folders in. With a book name, loose files go into a folder of their own and become
    /// one book, which also stops one book's "01.mp3" from replacing another's.
    func importFiles(_ urls: [URL], asBook name: String? = nil) {
        let known = Library.audioTypes.union(Library.captionTypes).union([Library.indexType])
        let wanted = urls.filter { Library.isFolder($0) || known.contains($0.pathExtension.lowercased()) }
        guard !wanted.isEmpty else {
            message = "Choose a book's audio files, or a folder of them, with any .srt caption files."
            return
        }
        isImporting = true
        let documents = self.documents
        // Captions that arrive later belong beside their audio file, wherever that is.
        let homes = Dictionary(grouping: parts, by: { $0.name.lowercased() })
            .compactMapValues { $0.count == 1 ? $0[0].audio.deletingLastPathComponent() : nil }
        // Books can be hundreds of megabytes, so copy away from the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            var problems: [String] = []
            var bookFolder: URL?
            for url in wanted {
                do {
                    if Library.isFolder(url) {
                        try Library.copyIn(url, to: documents, as: Library.freeName(url.lastPathComponent, in: documents))
                    } else if let name {
                        let folder = bookFolder ?? documents.appendingPathComponent(
                            Library.freeName(Library.safeName(name), in: documents), isDirectory: true)
                        if bookFolder == nil {
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            bookFolder = folder
                        }
                        try Library.copyIn(url, to: folder, library: documents)
                    } else {
                        let stem = url.deletingPathExtension().lastPathComponent.lowercased()
                        let home = Library.isAudio(url) ? nil : homes[stem]
                        try Library.copyIn(url, to: home ?? documents, library: documents)
                    }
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

    private static func safeName(_ name: String) -> String {
        let cleaned = name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespacesAndNewlines))
        return cleaned.isEmpty ? "Audiobook" : cleaned
    }

    private static func freeName(_ name: String, in folder: URL) -> String {
        var candidate = name, number = 2
        while FileManager.default.fileExists(atPath: folder.appendingPathComponent(candidate).path) {
            candidate = "\(name) \(number)"
            number += 1
        }
        return candidate
    }

    private static func copyIn(_ source: URL, to folder: URL, as name: String? = nil, library: URL? = nil) throws {
        let documents = library ?? folder
        let files = FileManager.default
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let real = source.resolvingSymlinksInPath()
        let inInbox = real.path.hasPrefix(documents.appendingPathComponent("Inbox").path + "/")
        if real.path.hasPrefix(documents.path + "/") && !inInbox { return }    // already here

        // Copy under a hidden name first, so a failed copy never replaces a good file.
        let partial = folder.appendingPathComponent(".import-\(UUID().uuidString)")
        defer { try? files.removeItem(at: partial) }
        try files.copyItem(at: source, to: partial)
        let target = folder.appendingPathComponent(name ?? source.lastPathComponent)
        if files.fileExists(atPath: target.path) { try files.removeItem(at: target) }
        try files.moveItem(at: partial, to: target)
        if inInbox { try? files.removeItem(at: source) }
    }

    func delete(_ book: Book) {
        do {
            for part in book.parts {
                try FileManager.default.removeItem(at: part.audio)
                let others = parts.filter { $0.path != part.path }
                for extra in [part.captions, part.index] {
                    if let extra, !others.contains(where: { $0.captions == extra || $0.index == extra }) {
                        try? FileManager.default.removeItem(at: extra)
                    }
                }
                progress[part.path] = nil
            }
            progress[book.id] = nil
            writeProgress()
            saved.groups.removeAll { $0.id == book.id }
            saveGroups()
            // Tidy away folders this has emptied. This fails harmlessly if anything else is in them.
            for folder in Set(book.parts.map(\.folder)) where !folder.isEmpty {
                let url = documents.appendingPathComponent(folder)
                if (try? FileManager.default.contentsOfDirectory(atPath: url.path))?
                    .allSatisfy({ $0 == ".DS_Store" }) == true { try? FileManager.default.removeItem(at: url) }
            }
        } catch {
            message = error.localizedDescription
        }
        rescan()
    }

    // MARK: Grouping

    private struct Saved: Codable {
        var groups: [SavedGroup] = []
        var splitFolders: Set<String> = []
    }

    /// Files that could go into this book: its own, and any that aren't part of another joined book.
    func available(for book: Book?) -> [BookPart] {
        let elsewhere = Set(books.filter { $0.isJoined && $0.id != book?.id }.flatMap(\.parts).map(\.path))
        return parts.filter { !elsewhere.contains($0.path) }
    }

    /// Makes a new joined book, or changes one. The files themselves don't move.
    func saveGroup(_ book: Book?, title: String, parts chosen: [BookPart]) {
        guard !chosen.isEmpty else { return }
        let id = book.map { $0.isJoined || $0.id.hasPrefix("folder:") || isSaved($0) ? $0.id : "group:" + UUID().uuidString }
            ?? "group:" + UUID().uuidString
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let group = SavedGroup(id: id, title: name.isEmpty ? chosen[0].name : name, paths: chosen.map(\.path))
        if progress[id] == nil, let start = startingPlace(in: chosen) {
            progress[id] = start
            writeProgress()
        }
        // Files taken out of a folder's book shouldn't regroup themselves.
        if let book {
            let kept = Set(chosen.map(\.path))
            for part in book.parts where !kept.contains(part.path) && !part.folder.isEmpty {
                saved.splitFolders.insert(part.folder)
            }
        }
        if let i = saved.groups.firstIndex(where: { $0.id == id }) { saved.groups[i] = group } else { saved.groups.append(group) }
        saveGroups()
        rescan()
    }

    func isSaved(_ book: Book) -> Bool { saved.groups.contains { $0.id == book.id } }

    /// Back to separate files.
    func split(_ book: Book) {
        saved.groups.removeAll { $0.id == book.id }
        for part in book.parts where !part.folder.isEmpty { saved.splitFolders.insert(part.folder) }
        saveGroups()
        rescan()
    }

    /// Carries your place and bookmarks over from separate files to the book they've been joined into.
    private func startingPlace(in chosen: [BookPart]) -> Progress? {
        // Where each file begins, for as long as the lengths of the files before it are known.
        var starts: [Double] = [0]
        for part in chosen.dropLast() {
            guard let length = progress[part.path]?.duration, length > 0 else { break }
            starts.append(starts[starts.count - 1] + length)
        }
        let known = Array(zip(chosen, starts))
        let marks = known.flatMap { part, start in
            (progress[part.path]?.marks ?? []).map { mark in
                Bookmark(time: mark.time + start, made: mark.made, note: mark.note)
            }
        }
        let heard = known.filter { (progress[$0.0.path]?.position ?? 0) > 30 }
        let latest = heard.max { lastHeard($0.0) < lastHeard($1.0) }
        if latest == nil && marks.isEmpty { return nil }
        let there = latest.flatMap { progress[$0.0.path] }
        var joined = Progress(position: (latest?.1 ?? 0) + (there?.position ?? 0), rate: there?.rate ?? 1)
        joined.marks = marks
        return joined
    }

    private func lastHeard(_ part: BookPart) -> Date { progress[part.path]?.history.first?.ended ?? .distantPast }

    private func saveGroups() {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        try? data.write(to: groupsFile, options: .atomic)
    }

    // MARK: Progress

    func update(_ id: String, _ change: (inout Progress) -> Void) {
        var item = progress[id] ?? Progress()
        change(&item)
        progress[id] = item
        writeProgress()
    }

    /// Does nothing if there's already a bookmark within a couple of seconds.
    func addBookmark(to id: String, at time: Double) {
        update(id) { saved in
            if !saved.marks.contains(where: { abs($0.time - time) < 2 }) { saved.marks.append(Bookmark(time: time)) }
        }
    }

    func removeBookmark(_ bookmark: Bookmark, from id: String) {
        update(id) { $0.marks.removeAll { $0.id == bookmark.id } }
    }

    func setNote(_ note: String, on bookmark: Bookmark, in id: String) {
        update(id) { saved in
            guard let i = saved.marks.firstIndex(where: { $0.id == bookmark.id }) else { return }
            saved.marks[i].note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private func writeProgress() {
        guard let data = try? JSONEncoder().encode(progress) else { return }
        try? data.write(to: progressFile, options: .atomic)
    }
}
