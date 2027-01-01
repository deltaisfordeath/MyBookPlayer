import SwiftUI

// These take the player as a plain value, not an observed one, so a long list
// isn't rebuilt four times a second while a book is playing.

/// Every caption in the book, with search. Tap a line to play from there.
struct TranscriptView: View {
    let captions: Captions
    let player: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @State private var phrase = ""
    @State private var results: [Cue]?
    @State private var here: Int?

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroller in
                List(results ?? captions.cues) { cue in
                    Button {
                        player.play(from: cue.start)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(clock(cue.start))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Color.secondary)
                            Text(cue.text)
                                .foregroundStyle(Color.primary)
                        }
                    }
                    .listRowBackground(cue.id == here ? Color.accentColor.opacity(0.15) : nil)
                }
                .listStyle(.plain)
                .overlay {
                    if let results, results.isEmpty { ContentUnavailableView.search(text: phrase) }
                }
                .onAppear {
                    here = captions.index(at: player.time)
                    DispatchQueue.main.async {
                        if let here { scroller.scrollTo(here, anchor: .center) }
                    }
                }
            }
            .searchable(text: $phrase, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "A phrase you remember")
            .autocorrectionDisabled()
            .task(id: phrase) { await search() }
            .navigationTitle("Find your place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func search() async {
        let wanted = phrase
        if Captions.normalize(wanted).isEmpty {
            results = nil
            return
        }
        try? await Task.sleep(nanoseconds: 200_000_000)     // wait for a pause in typing
        if Task.isCancelled { return }
        results = captions.search(wanted)
    }
}

/// Stretches of actual listening, newest first, with the words at each end.
struct HistoryView: View {
    let history: [Stretch]
    let captions: Captions?
    let player: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(history) { stretch in
                Section(stretch.began.formatted(date: .abbreviated, time: .shortened)) {
                    spot("Started", stretch.from)
                    if let asleep = stretch.sleepTimerAt { spot("Sleep timer set", asleep) }
                    spot("Stopped", stretch.to)
                }
            }
            .overlay {
                if history.isEmpty {
                    ContentUnavailableView("Nothing here yet", systemImage: "clock",
                                           description: Text("Each time you listen, where you started and stopped is saved here."))
                }
            }
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func spot(_ label: String, _ moment: Double) -> some View {
        Button {
            player.jump(to: moment)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(label) at \(clock(moment))")
                    .font(.subheadline.monospacedDigit())
                if let text = captions?.text(at: moment) {
                    Text(text)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(2)
                }
            }
        }
    }
}

/// The spots you've kept, in book order. Tap one to play from there.
struct BookmarksView: View {
    let bookmarks: [Bookmark]
    let bookID: String
    let captions: Captions?
    let player: PlayerModel
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Bookmark?
    @State private var isEditing = false
    @State private var note = ""

    var body: some View {
        NavigationStack {
            List(bookmarks) { bookmark in
                Button {
                    player.play(from: bookmark.time)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        if !bookmark.note.isEmpty {
                            Text(bookmark.note)
                                .font(.headline)
                                .foregroundStyle(Color.primary)
                        }
                        if let text = captions?.text(at: bookmark.time) {
                            Text(text)
                                .foregroundStyle(bookmark.note.isEmpty ? Color.primary : Color.secondary)
                                .lineLimit(2)
                        }
                        Text(place(of: bookmark))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Color.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete") { library.removeBookmark(bookmark, from: bookID) }
                        .tint(.red)
                    Button("Note") { edit(bookmark) }
                        .tint(.blue)
                }
                .contextMenu {
                    Button(bookmark.note.isEmpty ? "Add Note" : "Edit Note", systemImage: "pencil") { edit(bookmark) }
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        library.removeBookmark(bookmark, from: bookID)
                    }
                }
            }
            .overlay {
                if bookmarks.isEmpty {
                    ContentUnavailableView("No bookmarks", systemImage: "bookmark",
                                           description: Text("Add one from the bookmark button in the player."))
                }
            }
            .navigationTitle("Bookmarks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .alert("Bookmark note", isPresented: $isEditing) {
                TextField("Note", text: $note)
                Button("Save") {
                    if let editing { library.setNote(note, on: editing, in: bookID) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Leave it empty to remove the note.")
            }
        }
    }

    private func edit(_ bookmark: Bookmark) {
        editing = bookmark
        note = bookmark.note
        isEditing = true
    }

    private func place(of bookmark: Bookmark) -> String {
        let chapter = player.chapter(at: bookmark.time).map { ", " + $0.title } ?? ""
        return clock(bookmark.time) + chapter
    }
}

/// Chapters, with the scenes found by the Mac app underneath.
struct ContentsView: View {
    let chapters: [Chapter]
    let index: BookIndex?
    let reached: Double
    let player: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("showAllScenes") private var showAll = false
    @State private var here: Int?

    var body: some View {
        let rows = ContentsRow.list(chapters: chapters, index: index, reached: max(reached, player.time),
                                    showAll: showAll)
        NavigationStack {
            ScrollViewReader { scroller in
                List(rows) { row in
                    Button {
                        player.play(from: row.start)
                        dismiss()
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.isHidden ? "Scene you haven't reached" : row.title)
                                .font(row.isChapter ? .headline : .body)
                                .foregroundStyle(row.isHidden ? Color.secondary : Color.primary)
                                .padding(.leading, row.isChapter ? 0 : 16)
                            Spacer()
                            Text(clock(row.start))
                                .monospacedDigit()
                                .foregroundStyle(Color.secondary)
                        }
                    }
                    .listRowBackground(row.id == here ? Color.accentColor.opacity(0.15) : nil)
                }
                .onAppear {
                    here = rows.last { $0.start <= player.time + 0.5 }?.id
                    DispatchQueue.main.async {
                        if let here { scroller.scrollTo(here, anchor: .center) }
                    }
                }
            }
            .navigationTitle("Contents")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if index != nil {
                        Button(showAll ? "Hide Spoilers" : "Show All") { showAll.toggle() }
                    }
                }
            }
        }
    }
}
