import SwiftUI

/// A finished book: its index on the left, its captions on the right. Click anything to hear it.
struct PreviewView: View {
    let audio: URL
    @EnvironmentObject private var queue: Queue
    @StateObject private var player = PreviewPlayer()
    @State private var runs: [IndexRun] = []
    @State private var shownRun = ""
    @State private var phrase = ""
    @State private var results: [Cue]?
    @State private var following = true

    private var book: FinishedBook? { queue.finished.first { $0.audio == audio } }
    private var run: IndexRun? { runs.first { $0.id == shownRun } }

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                indexSide
                    .frame(minWidth: 230, idealWidth: 290, maxWidth: 420, maxHeight: .infinity)
                captionSide
                    .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            controls
                .padding(12)
        }
        .frame(minWidth: 680, minHeight: 460)
        .navigationTitle(audio.deletingPathExtension().lastPathComponent)
        .onAppear {
            player.open(audio: audio, captionFile: audio.deletingPathExtension().appendingPathExtension("srt"))
            loadIndexes()
        }
        // Picks up an index that finishes while this window is open.
        .onChange(of: queue.jobs.count) { _, _ in loadIndexes() }
        .onDisappear { player.pause() }
    }

    private func loadIndexes() {
        guard let book else { return }
        runs = queue.indexes(for: book)
        if run == nil { shownRun = queue.chosenIndex(for: book)?.id ?? runs.first?.id ?? "" }
    }

    // MARK: Index

    private var indexSide: some View {
        VStack(alignment: .leading, spacing: 0) {
            if runs.count > 1 {
                Picker("Index", selection: $shownRun) {
                    ForEach(runs) { run in Text(run.model).tag(run.id) }
                }
                .padding(10)
            }
            if let run {
                IndexList(run: run, current: run.entries.lastIndex { $0.start <= player.time + 0.3 }, player: player)
                    .equatable()
            } else {
                ContentUnavailableView("No index yet", systemImage: "list.bullet",
                                       description: Text("Use the book's Index menu in the main window to find its chapters and scenes."))
            }
        }
    }

    // MARK: Captions

    private var captionSide: some View {
        VStack(spacing: 0) {
            TextField("Find a phrase", text: $phrase)
                .textFieldStyle(.roundedBorder)
                .padding(10)
            if let captions = player.captions, !captions.cues.isEmpty {
                CaptionList(cues: results ?? captions.cues, current: captions.index(at: player.time),
                            following: following && results == nil, player: player)
                    .equatable()
                    .overlay {
                        if let results, results.isEmpty { ContentUnavailableView.search(text: phrase) }
                    }
            } else if let problem = player.problem {
                Text(problem)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: phrase) { await search() }
    }

    private func search() async {
        let wanted = phrase
        if Captions.normalize(wanted).isEmpty {
            results = nil
            return
        }
        try? await Task.sleep(nanoseconds: 200_000_000)     // wait for a pause in typing
        if Task.isCancelled { return }
        results = player.captions?.search(wanted)
    }

    // MARK: Controls

    private var controls: some View {
        HStack(spacing: 14) {
            Button { player.seek(to: player.time - 15) } label: { Image(systemName: "gobackward.15") }
                .help("Back 15 seconds")
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 20)
            }
            .help(player.isPlaying ? "Pause" : "Play")
            Button { player.seek(to: player.time + 30) } label: { Image(systemName: "goforward.30") }
                .help("Forward 30 seconds")
            Text(Queue.clock(player.time))
                .monospacedDigit()
            Slider(value: Binding(get: { min(player.time, max(player.duration, 1)) },
                                  set: { player.seek(to: $0) }),
                   in: 0...max(player.duration, 1))
            Text(Queue.clock(player.duration))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Toggle("Follow along", isOn: $following)
                .help("Keep the line being read in view")
        }
    }
}

// Both lists are Equatable so they're only redrawn when the current line changes,
// not several times a second while the book plays.

private struct IndexList: View, Equatable {
    let run: IndexRun
    let current: Int?
    let player: PreviewPlayer

    nonisolated static func == (a: IndexList, b: IndexList) -> Bool {
        a.run == b.run && a.current == b.current
    }

    var body: some View {
        List {
            ForEach(Array(run.entries.enumerated()), id: \.offset) { number, entry in
                Button { player.play(from: entry.start) } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(entry.title)
                            .fontWeight(entry.kind == "chapter" ? .bold : .regular)
                            .padding(.leading, entry.kind == "chapter" ? 0 : 12)
                        Spacer()
                        Text(Queue.clock(entry.start))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(number == current ? Color.accentColor.opacity(0.18) : Color.clear)
            }
        }
    }
}

private struct CaptionList: View, Equatable {
    let cues: [Cue]
    let current: Int?           // the caption's id, which is also its place in the whole book
    let following: Bool
    let player: PreviewPlayer

    nonisolated static func == (a: CaptionList, b: CaptionList) -> Bool {
        a.current == b.current && a.following == b.following && a.cues.count == b.cues.count
            && a.cues.first == b.cues.first && a.cues.last == b.cues.last
    }

    var body: some View {
        ScrollViewReader { scroller in
            List {
                ForEach(cues) { cue in
                    Button { player.play(from: cue.start) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(Queue.clock(cue.start))
                                .monospacedDigit()
                                .foregroundStyle(Color.secondary)
                                .frame(width: 60, alignment: .trailing)
                            Text(cue.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(cue.id == current ? Color.accentColor.opacity(0.18) : Color.clear)
                }
            }
            .onChange(of: current) { _, line in
                if following, let line { scroller.scrollTo(line, anchor: .center) }
            }
            .onChange(of: following) { _, now in
                if now, let current { scroller.scrollTo(current, anchor: .center) }
            }
        }
    }
}
