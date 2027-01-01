import Foundation

/// The captions joined into flowing paragraphs, for reading. Each piece remembers which caption it came from,
/// so the one being spoken can be highlighted and any of them can be tapped.
final class ReadingText: Sendable {
    struct Piece: Equatable, Sendable {
        let cue: Int            // the caption's place in the whole book
        let text: String
    }

    enum Opening: Equatable, Sendable {
        case chapter(String)
        case scene
    }

    struct Paragraph: Identifiable, Equatable, Sendable {
        let id: Int
        var opening: Opening?   // set when a chapter or scene starts here
        var pieces: [Piece]

        var length: Int { pieces.reduce(0) { $0 + $1.text.count + 1 } }

        /// How far through the paragraph a caption is, from 0 to 1.
        func place(of cue: Int) -> Double {
            var before = 0
            for piece in pieces {
                if piece.cue >= cue { break }
                before += piece.text.count + 1
            }
            return Double(before) / Double(max(length, 1))
        }
    }

    let paragraphs: [Paragraph]
    private let paragraphOfCue: [Int]

    /// Letters in a paragraph: break at a pause after `short`, at any sentence after `usual`,
    /// inside a caption after `long`, and no matter what after `limit`.
    private static let short = 160, usual = 280, long = 520, limit = 1_000

    /// `openings` are where chapters and scenes begin, in order.
    init(cues: [Cue], openings: [(start: Double, opening: Opening)]) {
        var done: [Paragraph] = []
        var pieces: [Piece] = []
        var opening: Opening?
        var length = 0

        func finish() {
            if !pieces.isEmpty { done.append(Paragraph(id: done.count, opening: opening, pieces: pieces)) }
            pieces = []
            opening = nil
            length = 0
        }
        func add(_ text: String, _ cue: Int) {
            pieces.append(Piece(cue: cue, text: text))
            length += text.count + 1
        }

        var next = 0
        for (i, cue) in cues.enumerated() {
            // Times from the audio's own chapters can fall slightly after the first word.
            var starting: Opening?
            while next < openings.count, openings[next].start <= cue.start + 0.5 {
                if case .chapter = openings[next].opening { starting = openings[next].opening }
                starting = starting ?? openings[next].opening
                next += 1
            }
            if let starting {
                finish()
                opening = starting
            }

            if length + cue.text.count > ReadingText.long, let cut = ReadingText.sentenceEnd(inside: cue.text) {
                add(String(cue.text[..<cut]), i)
                finish()
                add(cue.text[cut...].trimmingCharacters(in: .whitespaces), i)
            } else {
                add(cue.text, i)
            }

            let pause = i + 1 < cues.count ? cues[i + 1].start - cue.end : 0
            let atSentenceEnd = ReadingText.endsSentence(cue.text)
            if length >= ReadingText.limit || (atSentenceEnd
                && (length >= ReadingText.usual || (length >= ReadingText.short && pause >= 0.8))) {
                finish()
            }
        }
        finish()

        var places = [Int](repeating: 0, count: cues.count)
        for paragraph in done.reversed() {
            for piece in paragraph.pieces { places[piece.cue] = paragraph.id }
        }
        paragraphs = done
        paragraphOfCue = places
    }

    func paragraph(ofCue cue: Int?) -> Int? {
        guard let cue, paragraphOfCue.indices.contains(cue) else { return nil }
        return paragraphOfCue[cue]
    }

    private static let closers = CharacterSet(charactersIn: "\"'\u{201D}\u{2019})]")
    private static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "st", "prof", "sr", "jr", "capt", "col", "gen", "lt", "sgt", "rev", "vs", "no"]

    static func endsSentence(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: closers)
        guard let last = trimmed.last, "!?.\u{2026}".contains(last) else { return false }
        guard last == "." else { return true }
        let word = trimmed.dropLast().split(whereSeparator: { !$0.isLetter }).last.map { $0.lowercased() } ?? ""
        return !titles.contains(word)
    }

    /// Just after the last sentence that finishes part way through a caption.
    private static func sentenceEnd(inside text: String) -> String.Index? {
        var found: String.Index?
        for i in text.indices where text[i] == " " && endsSentence(String(text[..<i])) { found = i }
        return found
    }
}
