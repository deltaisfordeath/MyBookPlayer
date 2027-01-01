import Foundation

struct Cue: Identifiable, Equatable {
    let id: Int             // position in the list
    let start: Double       // seconds
    let end: Double
    let text: String
}

/// The captions for one book: reading the file, finding a time, finding a phrase.
final class Captions: Sendable {
    let cues: [Cue]
    private let searchable: [String]

    init(cues: [Cue]) {
        self.cues = cues
        self.searchable = cues.map { Captions.normalize($0.text) }
    }

    /// Joins the captions of several files, moving each one to where its file starts.
    convenience init(joining files: [(captions: Captions, start: Double)]) {
        let moved = files.flatMap { file in
            file.captions.cues.map { (start: $0.start + file.start, end: $0.end + file.start, text: $0.text) }
        }
        self.init(cues: moved.enumerated().map {
            Cue(id: $0.offset, start: $0.element.start, end: $0.element.end, text: $0.element.text)
        })
    }

    /// Reads .srt and .vtt text.
    convenience init(fileText: String) {
        let lines = fileText
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var found: [(start: Double, end: Double, text: String)] = []
        var i = 0
        while i < lines.count {
            let sides = lines[i].components(separatedBy: "-->")
            i += 1
            guard sides.count == 2,
                  let start = Captions.seconds(sides[0]),
                  let end = Captions.seconds(sides[1]) else { continue }
            var text: [String] = []
            while i < lines.count {
                let line = lines[i].trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.contains("-->") { break }
                text.append(line)
                i += 1
            }
            let joined = text.joined(separator: " ")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            if !joined.isEmpty { found.append((start, end, joined)) }
        }
        found.sort { $0.start < $1.start }
        self.init(cues: found.enumerated().map {
            Cue(id: $0.offset, start: $0.element.start, end: $0.element.end, text: $0.element.text)
        })
    }

    /// "01:02:03,450", "01:02:03.450" or "02:03.450", ignoring anything after it.
    static func seconds(_ stamp: String) -> Double? {
        guard let first = stamp.split(whereSeparator: { $0 == " " || $0 == "\t" }).first else { return nil }
        let parts = first.replacingOccurrences(of: ",", with: ".").components(separatedBy: ":")
        guard parts.count == 2 || parts.count == 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// The caption being spoken at a time, or the last one before it during a pause.
    func index(at time: Double) -> Int? {
        var low = 0, high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        return low == 0 ? nil : low - 1
    }

    func text(at time: Double) -> String? {
        index(at: time).map { cues[$0].text }
    }

    /// Captions where a phrase begins. Ignores case, accents and punctuation,
    /// and finds phrases that run over into the following captions.
    func search(_ phrase: String, limit: Int = 200) -> [Cue] {
        let wanted = Captions.normalize(phrase)
        guard !wanted.isEmpty else { return [] }
        var results: [Cue] = []
        for i in cues.indices {
            let own = searchable[i]
            var window = own
            var next = i + 1
            while next < searchable.count, window.utf8.count < own.utf8.count + wanted.utf8.count + 1 {
                window += " " + searchable[next]
                next += 1
            }
            if let match = window.range(of: wanted),
               window.utf8.distance(from: window.startIndex, to: match.lowerBound) < own.utf8.count {
                results.append(cues[i])
                if results.count == limit { break }
            }
        }
        return results
    }

    static func normalize(_ text: String) -> String {
        let plain = text
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .lowercased()
            .filter { $0 != "'" && $0 != "\u{2019}" }
        return plain.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }
}

func clock(_ seconds: Double) -> String {
    let total = seconds.isFinite ? max(0, Int(seconds)) : 0
    let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
    return hours > 0
        ? String(format: "%d:%02d:%02d", hours, minutes, secs)
        : String(format: "%d:%02d", minutes, secs)
}
