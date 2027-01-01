import SwiftUI

/// Chooses which files make up a book, and their order.
struct GroupEditor: View {
    let book: Book?             // nil when making a new one
    let start: [BookPart]
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: PlayerModel
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var chosen: [BookPart]

    init(book: Book?) {
        self.book = book
        start = book?.parts ?? []
        _title = State(initialValue: book?.title ?? "")
        _chosen = State(initialValue: book?.parts ?? [])
    }

    var body: some View {
        let others = library.available(for: book).filter { !chosen.contains($0) }
        NavigationStack {
            List {
                Section("Book name") {
                    TextField("Name", text: $title)
                }
                Section("Files, in order") {
                    if chosen.isEmpty {
                        Text("Add files from the list below.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(chosen) { part in PartLabel(part: part) }
                        .onMove { chosen.move(fromOffsets: $0, toOffset: $1) }
                        .onDelete { chosen.remove(atOffsets: $0) }
                }
                if chosen.count > 1 {
                    Button("Sort by name") {
                        chosen.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                    }
                    .buttonStyle(.borderless)
                }
                if !others.isEmpty {
                    Section("Other files") {
                        ForEach(others) { part in
                            HStack {
                                PartLabel(part: part)
                                Spacer()
                                Button { chosen.append(part) } label: {
                                    Image(systemName: "plus.circle.fill").font(.title3)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Add \(part.name)")
                            }
                        }
                    }
                }
            }
            .environment(\.editMode, .constant(.active))      // always shows the handles for dragging
            .navigationTitle(book == nil ? "New Book" : "Edit Book")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(chosen.isEmpty)
                }
            }
        }
    }

    private func save() {
        // Files that are moving into this book may be open on their own.
        if let open = player.book, open.id == book?.id || open.parts.contains(where: { chosen.contains($0) }) {
            player.close(open)
        }
        library.saveGroup(book, title: title, parts: chosen)
        dismiss()
    }
}

private struct PartLabel: View {
    let part: BookPart

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(part.name)
            if !part.folder.isEmpty || part.captions == nil {
                Text([part.folder, part.captions == nil ? "no captions" : ""].filter { !$0.isEmpty }.joined(separator: ", "))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
