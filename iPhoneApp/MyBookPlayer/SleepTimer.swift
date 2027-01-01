import Foundation

/// Counts down while a book plays, fades it out, then says when to stop.
struct SleepTimer: Equatable {
    enum Length: Equatable, Hashable {
        case minutes(Int)
        case endOfChapter
    }

    static let choices = [15, 30, 45, 60]

    let length: Length
    private(set) var left: Double       // seconds of listening

    init(minutes: Int) {
        length = .minutes(minutes)
        left = Double(minutes) * 60
    }

    /// `left` is how long until the chapter ends at the current speed.
    init(untilChapterEnd left: Double) {
        length = .endOfChapter
        self.left = left
    }

    /// Short at the end of a chapter, so its last lines aren't lost.
    var fadeLength: Double { length == .endOfChapter ? 5 : 20 }

    var volume: Float { Float(min(1, max(0, left / fadeLength))) }

    var isOver: Bool { left <= 0 }

    mutating func listened(for seconds: Double) { left -= seconds }

    mutating func chapterEnds(in seconds: Double) { left = seconds }
}
