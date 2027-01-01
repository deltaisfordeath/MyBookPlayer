import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: PlayerModel
    @State private var showingImporter = false
    @State private var bookToDelete: Book?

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
                    }
                }
            }
            .overlay {
                if library.books.isEmpty && !library.isImporting {
                    ContentUnavailableView {
                        Label("No books yet", systemImage: "headphones")
                    } description: {
                        Text("Add a book's .m4b file and its .srt caption file together.")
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
                        Button { showingImporter = true } label: {
                            Label("Add files", systemImage: "plus")
                        }
                    }
                }
            }
            .refreshable { library.rescan() }
        }
        .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.item],
                      allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): library.importFiles(urls)
            case .failure(let error): library.message = error.localizedDescription
            }
        }
        .alert("Delete this book from your iPhone?", isPresented: isPresent($bookToDelete),
               presenting: bookToDelete) { book in
            Button("Delete", role: .destructive) {
                player.close(book)
                library.delete(book)
            }
            Button("Cancel", role: .cancel) {}
        } message: { book in
            Text("\(book.title) and its listening history will be removed.")
        }
        .alert("Something needs attention", isPresented: isPresent($library.message),
               presenting: library.message) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(text)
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
            if book.captions == nil {
                Label("No caption file", systemImage: "captions.bubble")
                    .font(.subheadline)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
    }
}
