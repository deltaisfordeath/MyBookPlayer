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

struct ChaptersView: View {
    let chapters: [Chapter]
    let player: PlayerModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(chapters) { chapter in
                Button {
                    player.jump(to: chapter.start)
                    dismiss()
                } label: {
                    HStack {
                        Text(chapter.title)
                            .foregroundStyle(Color.primary)
                        Spacer()
                        Text(clock(chapter.start))
                            .monospacedDigit()
                            .foregroundStyle(Color.secondary)
                    }
                }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}
