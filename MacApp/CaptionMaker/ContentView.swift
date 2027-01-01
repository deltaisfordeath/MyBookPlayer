import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var queue: Queue
    @AppStorage("language") private var language = "en"
    @AppStorage("fast") private var fast = false
    @State private var isOverDrop = false
    @State private var choosing = false
    @State private var severalFiles: [URL] = []
    @State private var askingAboutSeveral = false
    @State private var bookName = ""

    private let languages = [("en", "English"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
                             ("it", "Italian"), ("pt", "Portuguese")]

    var body: some View {
        VStack(spacing: 0) {
            dropArea
                .padding(20)
            options
                .padding(.horizontal, 20)
                .padding(.bottom, 16)
            Divider()
            List {
                if !queue.jobs.isEmpty {
                    Section("In progress") {
                        ForEach(queue.jobs) { job in JobRow(job: job) }
                    }
                }
                Section("Finished") {
                    if queue.finished.isEmpty {
                        Text("Books you make will show up here, ready to share.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(queue.finished) { book in FinishedRow(book: book) }
                }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.audio, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { take(urls) }
        }
        .alert("Are these \(severalFiles.count) files one book?", isPresented: $askingAboutSeveral) {
            TextField("Book name", text: $bookName)
            Button("One Book") {
                let name = bookName.trimmingCharacters(in: .whitespaces)
                queue.add(severalFiles, joinedAs: name.isEmpty ? "Audiobook" : name, language: language, fast: fast)
            }
            Button("\(severalFiles.count) Separate Books") {
                queue.add(severalFiles, joinedAs: nil, language: language, fast: fast)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One book joins them in name order, with a chapter for each file.")
        }
    }

    private var dropArea: some View {
        VStack(spacing: 10) {
            Image(systemName: "waveform.badge.plus")
                .font(.system(size: 36))
                .foregroundStyle(Color.accentColor)
            Text("Drop an audiobook here")
                .font(.title2)
            Text("One audio file, or a folder of tracks")
                .foregroundStyle(.secondary)
            Button("Choose…") { choosing = true }
        }
        .frame(maxWidth: .infinity, minHeight: 170)
        .background(isOverDrop ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isOverDrop ? Color.accentColor : Color.secondary.opacity(0.4),
                              style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
        }
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            take(files)
            return !files.isEmpty
        } isTargeted: { isOverDrop = $0 }
    }

    private var options: some View {
        HStack {
            Picker("Language", selection: $language) {
                ForEach(languages, id: \.0) { code, name in Text(name).tag(code) }
            }
            .fixedSize()
            Spacer()
            Toggle("Faster, less accurate", isOn: $fast)
                .disabled(language != "en")
                .help("Uses a smaller speech model. English only.")
        }
    }

    private func take(_ urls: [URL]) {
        if urls.isEmpty { return }
        let areLooseFiles = urls.count > 1 && !urls.contains(where: \.hasDirectoryPath)
        if areLooseFiles {
            severalFiles = urls
            bookName = urls[0].deletingLastPathComponent().lastPathComponent
            askingAboutSeveral = true
        } else {
            queue.add(urls, joinedAs: nil, language: language, fast: fast)
        }
    }
}

private struct JobRow: View {
    let job: Job
    @EnvironmentObject private var queue: Queue

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(job.name)
                    .font(.headline)
                if !job.task.isEmpty { Text(job.task) }
                if case .failed(let reason) = job.state {
                    Text(reason)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                } else {
                    if job.state == .working {
                        if let fraction = job.fraction {
                            ProgressView(value: fraction)
                        } else {
                            ProgressView().progressViewStyle(.linear)
                        }
                    }
                    Text(job.text)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            switch job.state {
            case .waiting, .working:
                Button("Stop") { queue.stop(job.id) }
            case .stopped, .failed:
                Button(job.state == .stopped ? "Resume" : "Try Again") { queue.resume(job.id) }
                Button("Remove") { queue.remove(job.id) }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct FinishedRow: View {
    let book: FinishedBook
    @EnvironmentObject private var queue: Queue
    @EnvironmentObject private var models: ModelStore
    @State private var comparing = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(book.name)
                    .font(.headline)
                Text("\(ByteCountFormatter.string(fromByteCount: book.bytes, countStyle: .file)) audio, captions\(book.index == nil ? "" : " and index")")
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button("Preview") { openWindow(id: "preview", value: book.audio) }
                .help("Read the captions and index, and play from any line")
            Menu("Index") {
                Section("Find chapters and scenes with") {
                    ForEach(models.models) { model in
                        Button(model.name) {
                            queue.makeIndex(of: book, with: model,
                                            key: model.kind.usesKey ? KeyStore.key(for: model.id) : nil)
                        }
                    }
                }
                Divider()
                Button("Compare Indexes…") { comparing = true }
                    .disabled(book.index == nil)
                SettingsLink { Text("Change Models…") }
            }
            .fixedSize()
            ShareButton(title: "Share", files: book.files)
                .fixedSize()
        }
        .padding(.vertical, 4)
        .sheet(isPresented: $comparing) { CompareView(book: book) }
        .contextMenu {
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting(book.files)
            }
            Button("Copy Caption File") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([book.captions as NSURL])
            }
        }
    }
}

/// The standard macOS share menu: AirDrop, Mail, Messages and so on.
private struct ShareButton: NSViewRepresentable {
    let title: String
    let files: [URL]

    func makeCoordinator() -> Coordinator { Coordinator(files: files) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(title: title, target: context.coordinator, action: #selector(Coordinator.share(_:)))
        button.bezelStyle = .rounded
        button.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        context.coordinator.files = files
    }

    final class Coordinator: NSObject {
        var files: [URL]
        init(files: [URL]) { self.files = files }

        @MainActor @objc func share(_ button: NSButton) {
            NSSharingServicePicker(items: files.map { $0 as NSURL })
                .show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }
}
