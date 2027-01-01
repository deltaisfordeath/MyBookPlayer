import SwiftUI

struct PlayerView: View {
    let book: Book
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: PlayerModel
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case transcript, history, contents, bookmarks
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 18) {
            CaptionPane(captions: player.captions, text: player.text, time: player.time, scrubTime: player.scrubTime,
                        hasFile: book.hasCaptions, player: player)

            if let problem = player.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            VStack(spacing: 6) {
                HStack {
                    Text(player.chapter(at: player.shownTime)?.title ?? " ")
                        .lineLimit(1)
                    Spacer()
                    if let back = player.returnTime, player.scrubTime == nil {
                        Button { player.goBack() } label: {
                            Label("Back to \(clock(back))", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                    }
                }
                .font(.subheadline)
                .frame(minHeight: 36)

                BookBar(time: player.shownTime, duration: player.duration,
                        marks: player.knownChapters.map(\.start), bookmarks: bookmarks.map(\.time),
                        onDrag: { player.scrub(to: $0) }, onEnd: { player.endScrub() },
                        onStep: { player.skip($0) })

                HStack {
                    Text(clock(player.shownTime))
                    Spacer()
                    Text("-" + clock(player.duration - player.shownTime))
                }
                // Laid over the row, so it stays centered however wide the times are.
                .overlay { Text(percentDone) }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
            }

            VStack(spacing: 4) {
                FineStrip(time: player.shownTime, duration: player.duration,
                          scrubbing: player.scrubTime != nil,
                          onDrag: { player.scrub(to: $0) }, onEnd: { player.endScrub() })
                Text("Drag the ruler for small moves")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 44) {
                Button { player.skip(-15) } label: {
                    Image(systemName: "gobackward.15").font(.title)
                }
                .accessibilityLabel("Back 15 seconds")
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 68))
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.skip(30) } label: {
                    Image(systemName: "goforward.30").font(.title)
                }
                .accessibilityLabel("Forward 30 seconds")
            }

            HStack {
                Button { sheet = .transcript } label: {
                    Label("Find", systemImage: "magnifyingglass")
                }
                .disabled(player.captions == nil)
                Spacer()
                Button { sheet = .history } label: {
                    Label("History", systemImage: "clock.arrow.circlepath")
                }
                Spacer()
                SleepButton(timer: player.sleepTimer, hasChapters: !player.knownChapters.isEmpty, player: player)
                Spacer()
                Menu {
                    ForEach(PlayerModel.speeds, id: \.self) { speed in
                        Button { player.setRate(speed) } label: {
                            if speed == player.rate {
                                Label(speedName(speed), systemImage: "checkmark")
                            } else {
                                Text(speedName(speed))
                            }
                        }
                    }
                } label: {
                    Text(speedName(player.rate)).monospacedDigit()
                }
                .accessibilityLabel("Speed, \(speedName(player.rate))")
            }
            .font(.subheadline)
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Add Bookmark Here", systemImage: "plus") { player.addBookmark() }
                    Button("View Bookmarks", systemImage: "list.bullet") { sheet = .bookmarks }
                        .disabled(bookmarks.isEmpty)
                } label: {
                    Label("Bookmarks", systemImage: isAtBookmark ? "bookmark.fill" : "bookmark")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                if !player.chapters.isEmpty || player.index != nil {
                    Button { sheet = .contents } label: {
                        Label("Contents", systemImage: "list.bullet")
                    }
                }
            }
        }
        .onAppear { player.open(book) }
        .sensoryFeedback(.success, trigger: bookmarks.count) { before, now in now > before }
        .sheet(item: $sheet) { which in
            switch which {
            case .transcript:
                if let captions = player.captions {
                    TranscriptView(captions: captions, player: player)
                }
            case .history:
                HistoryView(history: library.progress[book.id]?.history ?? [],
                            captions: player.captions, player: player)
            case .bookmarks:
                BookmarksView(bookmarks: bookmarks, bookID: book.id, captions: player.captions, player: player)
            case .contents:
                ContentsView(chapters: player.chapters, index: player.index,
                             reached: library.progress[book.id]?.reached ?? 0, player: player)
            }
        }
    }

    private var bookmarks: [Bookmark] { library.progress[book.id]?.marks ?? [] }

    /// Fills in the icon around a bookmark, which also shows that a new one was saved.
    private var isAtBookmark: Bool { bookmarks.contains { abs($0.time - player.shownTime) < 5 } }

    /// Rounded down, so 100% only shows at the very end.
    private var percentDone: String {
        guard player.duration > 0 else { return "" }
        return "\(Int(100 * min(max(player.shownTime / player.duration, 0), 1)))%"
    }

    private func speedName(_ speed: Float) -> String {
        String(format: "%g×", Double(speed))
    }
}

/// Sets the sleep timer, and shows how long is left once it's running.
private struct SleepButton: View {
    let timer: SleepTimer?
    let hasChapters: Bool
    let player: PlayerModel

    var body: some View {
        Menu {
            ForEach(SleepTimer.choices, id: \.self) { minutes in
                Button("\(minutes) minutes") { player.setSleepTimer(.minutes(minutes)) }
            }
            if hasChapters {
                Button("End of chapter") { player.setSleepTimer(.endOfChapter) }
            }
            if timer != nil {
                Button("Turn off", role: .destructive) { player.cancelSleepTimer() }
            }
        } label: {
            Label(timer.map { clock($0.left.rounded(.up)) } ?? "Sleep",
                  systemImage: timer == nil ? "moon.zzz" : "moon.zzz.fill")
                .monospacedDigit()
        }
        .accessibilityLabel(timer.map { "Sleep timer, \(clock($0.left.rounded(.up))) left" } ?? "Sleep timer")
    }
}

/// The book's text. It follows along on its own until you scroll it.
private struct CaptionPane: View {
    let captions: Captions?
    let text: ReadingText?
    let time: Double
    let scrubTime: Double?
    let hasFile: Bool
    let player: PlayerModel

    var body: some View {
        ZStack {
            if let captions, let text {
                // The text stays put underneath while scrubbing, showing the spot you left.
                FollowingText(text: text, current: captions.index(at: time), player: player)
                    .equatable()
                if let scrubTime {
                    ScrubPreview(captions: captions, time: scrubTime)
                }
            } else {
                Text(hasFile
                     ? "Loading captions…"
                     : "This book has no captions. Add an .srt file with the same name as the audio file.")
                    .foregroundStyle(.secondary)
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

/// The whole book as paragraphs. Scroll anywhere and tap the words to play from them.
/// Equatable so that it's only redrawn when the spoken words change, not on every clock tick.
private struct FollowingText: View, Equatable {
    let text: ReadingText
    let current: Int?           // the caption being spoken
    let player: PlayerModel
    @State private var following = true
    @Environment(\.dynamicTypeSize) private var typeSize

    nonisolated static func == (a: FollowingText, b: FollowingText) -> Bool {
        a.text === b.text && a.current == b.current
    }

    var body: some View {
        let here = text.paragraph(ofCue: current)
        ScrollViewReader { scroller in
            List(text.paragraphs) { paragraph in
                ParagraphRow(paragraph: paragraph,
                             highlighted: paragraph.pieces.contains { $0.cue == current } ? current : nil)
                    .equatable()
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, 0)
            // Each caption's words are a link to that caption.
            .environment(\.openURL, OpenURLAction { url in
                if let cue = FlowingText.cue(from: url), let cues = player.captions?.cues, cues.indices.contains(cue) {
                    following = true
                    player.play(from: cues[cue].start)
                }
                return .handled
            })
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { following = false }      // your finger, not the app
            }
            .onAppear {
                DispatchQueue.main.async { show(here, scroller) }
            }
            // The chapters or index arrived after the captions, so the paragraphs have changed.
            .onChange(of: ObjectIdentifier(text)) { _, _ in
                DispatchQueue.main.async { show(here, scroller) }
            }
            .onChange(of: current) { old, new in
                let before = text.paragraph(ofCue: old) ?? 0, now = text.paragraph(ofCue: new) ?? 0
                // A big move (scrubbing, a chapter, a skip) always brings the text along.
                let isNext = abs(now - before) <= 1
                if !isNext { following = true }
                guard following else { return }
                if !isNext {
                    show(now, scroller)
                } else if now != before || isTall(now) {
                    withAnimation { show(now, scroller) }
                }
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        following = true
                        show(here, scroller)
                    } label: {
                        Label("Current line", systemImage: "scope")
                            .font(.subheadline)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .padding(.bottom, 10)
                }
            }
        }
    }

    /// Too tall to fit on screen all at once, so it has to scroll as it's read.
    private func isTall(_ paragraph: Int) -> Bool {
        typeSize >= .xxLarge || text.paragraphs[paragraph].length > 420
    }

    private func show(_ paragraph: Int?, _ scroller: ScrollViewProxy) {
        let paragraph = paragraph ?? 0
        guard text.paragraphs.indices.contains(paragraph) else { return }
        // Most paragraphs sit in the middle while the highlight moves through them. For a tall one, line up
        // the spoken words with the same point in the window, which always keeps them in view.
        let y = isTall(paragraph) ? text.paragraphs[paragraph].place(of: current ?? 0) : 0.5
        scroller.scrollTo(paragraph, anchor: UnitPoint(x: 0.5, y: y))
    }
}

/// One paragraph, with a rule above it where a chapter or scene begins.
private struct ParagraphRow: View, Equatable {
    let paragraph: ReadingText.Paragraph
    let highlighted: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let opening = paragraph.opening {
                if paragraph.id > 0 {
                    Divider()
                        .padding(.top, 18)
                }
                if case .chapter(let title) = opening {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(Color.secondary)
                        .accessibilityAddTraits(.isHeader)
                }
            }
            FlowingText(pieces: paragraph.pieces, highlighted: highlighted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Captions run together as ordinary text, with one of them highlighted.
private struct FlowingText: View {
    let pieces: [ReadingText.Piece]
    let highlighted: Int?

    var body: some View {
        Text(styled)
            .font(.title3)
            .lineSpacing(3)
            .tint(Color.primary)        // links would otherwise be blue
    }

    private var styled: AttributedString {
        var whole = AttributedString()
        for (i, piece) in pieces.enumerated() {
            var part = AttributedString(piece.text)
            part.link = URL(string: "caption:\(piece.cue)")
            if piece.cue == highlighted { part.backgroundColor = Color.accentColor.opacity(0.35) }
            if i > 0 { whole += AttributedString(" ") }
            whole += part
        }
        return whole
    }

    static func cue(from url: URL) -> Int? {
        let text = url.absoluteString
        return text.hasPrefix("caption:") ? Int(text.dropFirst("caption:".count)) : nil
    }
}

/// The words around your finger while scrubbing.
private struct ScrubPreview: View {
    let captions: Captions
    let time: Double

    var body: some View {
        let current = captions.index(at: time)
        let middle = current ?? 0
        let nearby = max(0, middle - 2)...min(captions.cues.count - 1, middle + 6)
        ScrollView {
            FlowingText(pieces: captions.cues[nearby].map { ReadingText.Piece(cue: $0.id, text: $0.text) },
                        highlighted: current)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.accentColor.opacity(0.15))
        .background(Color(uiColor: .systemBackground))      // hides the text underneath
        .allowsHitTesting(false)
    }
}

/// The whole book, end to end, with a small line for each chapter and a dot for each bookmark.
private struct BookBar: View {
    let time: Double
    let duration: Double
    let marks: [Double]
    let bookmarks: [Double]
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    let onStep: (Double) -> Void

    var body: some View {
        GeometryReader { space in
            let width = max(space.size.width, 1)
            let fraction = CGFloat(duration > 0 ? min(max(time / duration, 0), 1) : 0)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.25)).frame(height: 8)
                Capsule().fill(Color.accentColor).frame(width: width * fraction, height: 8)
                if duration > 0 {
                    ForEach(marks.indices, id: \.self) { i in
                        Rectangle().fill(Color.primary.opacity(0.35))
                            .frame(width: 1, height: 14)
                            .offset(x: width * CGFloat(min(marks[i] / duration, 1)))
                    }
                }
                if duration > 0 {
                    ForEach(bookmarks.indices, id: \.self) { i in
                        Circle().fill(Color.orange)
                            .frame(width: 7, height: 7)
                            .offset(x: width * CGFloat(min(bookmarks[i] / duration, 1)) - 3.5, y: -12)
                    }
                }
                Circle().fill(Color.accentColor).frame(width: 24, height: 24)
                    .offset(x: width * fraction - 12)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        if duration > 0 { onDrag(Double(min(max(drag.location.x / width, 0), 1)) * duration) }
                    }
                    .onEnded { _ in onEnd() }
            )
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Place in book")
        .accessibilityValue("\(clock(time)) of \(clock(duration))")
        .accessibilityAdjustableAction { direction in
            onStep(direction == .increment ? 30 : -30)
        }
    }
}

/// A ruler that slides under a fixed needle. One point of movement is one second.
private struct FineStrip: View {
    let time: Double
    let duration: Double
    let scrubbing: Bool
    let onDrag: (Double) -> Void
    let onEnd: () -> Void
    @State private var startTime: Double?

    var body: some View {
        Canvas { context, size in
            let middle = Double(size.width) / 2
            let first = Int(((time - middle) / 10).rounded(.down))
            let last = Int(((time + middle) / 10).rounded(.up))
            for step in first...last {
                let moment = Double(step) * 10
                if moment < 0 || moment > duration { continue }
                let isMinute = step % 6 == 0
                let x = middle + moment - time
                let height: CGFloat = isMinute ? size.height * 0.5 : size.height * 0.25
                let line = CGRect(x: x, y: size.height - height, width: 1, height: height)
                context.fill(Path(line), with: .color(.secondary))
                if isMinute {
                    context.draw(Text(clock(moment)).font(.caption2).foregroundStyle(.secondary),
                                 at: CGPoint(x: x, y: size.height * 0.25))
                }
            }
            let needle = CGRect(x: middle - 1, y: 0, width: 2, height: size.height)
            context.fill(Path(needle), with: .color(.accentColor))
        }
        .frame(height: 48)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { drag in
                    let start = startTime ?? time
                    startTime = start
                    onDrag(start - Double(drag.translation.width))
                }
                .onEnded { _ in onEnd() }
        )
        // Also covers drags that iOS cuts short, such as by a phone call.
        .onChange(of: scrubbing) { _, now in if !now { startTime = nil } }
        .accessibilityHidden(true)      // the book bar above already does this job in VoiceOver
    }
}
