import SwiftUI

struct PlayerView: View {
    let book: Book
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var player: PlayerModel
    @State private var sheet: Sheet?

    private enum Sheet: String, Identifiable {
        case transcript, history, contents
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 18) {
            CaptionPane(captions: player.captions, time: player.time, scrubTime: player.scrubTime,
                        hasFile: book.captions != nil, player: player)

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
                        marks: player.knownChapters.map(\.start),
                        onDrag: { player.scrub(to: $0) }, onEnd: { player.endScrub() },
                        onStep: { player.skip($0) })

                HStack {
                    Text(clock(player.shownTime))
                    Spacer()
                    Text("-" + clock(player.duration - player.shownTime))
                }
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
                if !player.chapters.isEmpty || player.index != nil {
                    Button { sheet = .contents } label: {
                        Label("Contents", systemImage: "list.bullet")
                    }
                }
            }
        }
        .onAppear { player.open(book) }
        .sheet(item: $sheet) { which in
            switch which {
            case .transcript:
                if let captions = player.captions {
                    TranscriptView(captions: captions, player: player)
                }
            case .history:
                HistoryView(history: library.progress[book.id]?.history ?? [],
                            captions: player.captions, player: player)
            case .contents:
                ContentsView(chapters: player.chapters, index: player.index,
                             reached: library.progress[book.id]?.reached ?? 0, player: player)
            }
        }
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
    let time: Double
    let scrubTime: Double?
    let hasFile: Bool
    let player: PlayerModel

    var body: some View {
        ZStack {
            if let captions {
                // The list stays put underneath while scrubbing, showing the spot you left.
                FollowingText(captions: captions, current: captions.index(at: time), player: player)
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

/// Every line of the book. Scroll anywhere and tap a line to play from it.
/// Equatable so that it's only redrawn when the spoken line changes, not on every clock tick.
private struct FollowingText: View, Equatable {
    let captions: Captions
    let current: Int?
    let player: PlayerModel
    @State private var following = true

    nonisolated static func == (a: FollowingText, b: FollowingText) -> Bool {
        a.captions === b.captions && a.current == b.current
    }

    var body: some View {
        ScrollViewReader { scroller in
            List(captions.cues) { cue in
                Button {
                    following = true
                    player.play(from: cue.start)
                } label: {
                    Text(cue.text)
                        .font(.title3)
                        .foregroundStyle(cue.id == current ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .listRowBackground(cue.id == current ? Color.accentColor.opacity(0.15) : Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting { following = false }      // your finger, not the app
            }
            .onAppear {
                DispatchQueue.main.async { show(current, scroller) }
            }
            .onChange(of: current) { old, new in
                // A big move (scrubbing, a chapter, a skip) always brings the text along.
                let isNextLine = abs((new ?? 0) - (old ?? 0)) <= 2
                if !isNextLine { following = true }
                guard following else { return }
                if isNextLine {
                    withAnimation { show(new, scroller) }
                } else {
                    show(new, scroller)
                }
            }
            .overlay(alignment: .bottom) {
                if !following {
                    Button {
                        following = true
                        show(current, scroller)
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

    private func show(_ line: Int?, _ scroller: ScrollViewProxy) {
        scroller.scrollTo(line ?? 0, anchor: .center)
    }
}

/// The lines around your finger while scrubbing.
private struct ScrubPreview: View {
    let captions: Captions
    let time: Double

    var body: some View {
        let current = captions.index(at: time)
        let middle = current ?? 0
        let nearby = max(0, middle - 2)...min(captions.cues.count - 1, middle + 3)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(captions.cues[nearby]) { cue in
                    Text(cue.text)
                        .font(cue.id == current ? .title3.weight(.semibold) : .body)
                        .foregroundStyle(cue.id == current ? .primary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.accentColor.opacity(0.15))
        .background(Color(uiColor: .systemBackground))      // hides the list underneath
    }
}

/// The whole book, end to end, with a small mark for each chapter.
private struct BookBar: View {
    let time: Double
    let duration: Double
    let marks: [Double]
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
