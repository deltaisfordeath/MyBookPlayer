import Foundation

/// The chapters and scenes found by the Mac app.
struct BookIndex: Decodable {
    struct Entry: Decodable, Equatable {
        let start: Double
        let kind: String
        let title: String

        var isChapter: Bool { kind == "chapter" }
    }

    let entries: [Entry]

    /// Joins the indexes of several files, moving each one to where its file starts.
    static func joining(_ files: [(index: BookIndex, start: Double)]) -> BookIndex {
        BookIndex(entries: files.flatMap { file in
            file.index.entries.map { Entry(start: $0.start + file.start, kind: $0.kind, title: $0.title) }
        })
    }

    static func read(_ url: URL) -> BookIndex? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BookIndex.self, from: data)
    }
}

/// One line of the Contents list.
struct ContentsRow: Identifiable, Equatable {
    let id: Int
    let start: Double
    let title: String
    let isChapter: Bool
    let isHidden: Bool          // a scene you haven't reached, so its title could be a spoiler

    /// Chapters from the audio file are used if there are any; otherwise, those in the index.
    static func list(chapters: [Chapter], index: BookIndex?, reached: Double, showAll: Bool) -> [ContentsRow] {
        let entries = index?.entries ?? []
        var items: [(start: Double, title: String, isChapter: Bool)] = chapters.isEmpty
            ? entries.filter(\.isChapter).map { ($0.start, $0.title, true) }
            : chapters.map { ($0.start, $0.title, true) }
        items += entries.filter { !$0.isChapter }.map { ($0.start, $0.title, false) }
        items.sort { ($0.start, $0.isChapter ? 0 : 1) < ($1.start, $1.isChapter ? 0 : 1) }
        return items.enumerated().map { number, item in
            ContentsRow(id: number, start: item.start, title: item.title, isChapter: item.isChapter,
                        isHidden: !item.isChapter && !showAll && item.start > reached)
        }
    }
}
