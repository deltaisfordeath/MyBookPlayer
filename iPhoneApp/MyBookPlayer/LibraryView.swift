import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: PlayerModel
    @State private var showingImporter = false
    @State private var bookToDelete: Book?
    @State private var editing: Editing?
    @State private var looseFiles: [URL] = []
    @State private var askingAboutLoose = false
    @State private var bookName = ""

    private struct Editing: Identifiable {
        let id = UUID()
        let book: Book?
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.books) { book in
                    NavigationLink(value: book) {
                        BookRow(book: book, progress: library.progress[book.id])
                    }
                    .swipeActions {
                        Button("Delete") { bookToDelete = book }
                            .tint(.red)
                        Button(book.isJoined ? "Edit" : "Group") { editing = Editing(book: book) }
                            .tint(.blue)
                    }
                    .contextMenu {
                        Button(book.isJoined ? "Edit Name and Files" : "Group with Other Files") {
                            editing = Editing(book: book)
                        }
                        if book.isJoined {
                            Button("Split into Separate Files") {
                                player.close(book)
                                library.split(book)
                            }
                        }
                        Button("Delete", role: .destructive) { bookToDelete = book }
                    }
                }
            }
            .overlay {
                if library.books.isEmpty && !library.isImporting {
                    ContentUnavailableView {
                        Label("No books yet", systemImage: "headphones")
                    } description: {
                        Text("Add a book's audio files, or a folder of them, along with any .srt caption files.")
                    } actions: {
                        Button("Add files") { showingImporter = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("MyBookPlayer")
            .navigationDestination(for: Book.self) { book in
                PlayerView(book: book)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if library.isImporting {
                        ProgressView()
                    } else {
                        Menu {
                            Button("Add Files or a Folder") { showingImporter = true }
                            Button("Group Files into a Book") { editing = Editing(book: nil) }
                                .disabled(library.books.isEmpty)
                        } label: {
                            Label("Add", systemImage: "plus")
                        }
                    }
                }
            }
            .refreshable { library.rescan() }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item, .folder],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): bringIn(urls)
            case .failure(let error): library.message = error.localizedDescription
            }
        }
        .sheet(item: $editing) { GroupEditor(book: $0.book) }
        .alert("Are these \(looseFiles.filter(Library.isAudio).count) audio files one book?",
               isPresented: $askingAboutLoose) {
            TextField("Book name", text: $bookName)
            Button("One Book") { library.importFiles(looseFiles, asBook: bookName) }
            Button("Separate Books") { library.importFiles(looseFiles) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One book plays them in name order, with a chapter for each file. You can change the order later.")
        }
        .alert("Delete this book from your iPhone?", isPresented: isPresent($bookToDelete),
               presenting: bookToDelete) { book in
            Button("Delete", role: .destructive) {
                player.close(book)
                library.delete(book)
            }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text(book.isJoined
                 ? "All \(book.parts.count) files in \(book.title) and its listening history will be removed."
                 : "\(book.title) and its listening history will be removed.")
        }
        .alert("Something needs attention", isPresented: isPresent($library.message),
               presenting: library.message) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(text)
        }
    }

    private func bringIn(_ urls: [URL]) {
        let folders = urls.filter(Library.isFolder)
        let loose = urls.filter { !Library.isFolder($0) }
        let audio = loose.filter(Library.isAudio)
        if audio.count > 1 {
            if !folders.isEmpty { library.importFiles(folders) }
            looseFiles = loose
            bookName = audio[0].deletingLastPathComponent().lastPathComponent
            askingAboutLoose = true
        } else {
            library.importFiles(urls)
        }
    }

    private func isPresent<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil },
                set: { if !$0 { value.wrappedValue = nil } })
    }
}

private struct BookRow: View {
    let book: Book
    let progress: Progress?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(book.title)
                .font(.headline)
            if let progress, progress.duration > 0 {
                ProgressView(value: min(progress.position, progress.duration), total: progress.duration)
                Text("\(clock(progress.duration - progress.position)) left")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if book.isJoined {
                Text("\(book.parts.count) files")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if book.partsWithoutCaptions > 0 {
                Label(book.hasCaptions ? "\(book.partsWithoutCaptions) files have no captions" : "No captions",
                      systemImage: "captions.bubble")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
            if book.missing > 0 {
                Label("\(book.missing) files are missing", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }
}
