import AVFoundation
import Foundation

/// Several audio files played as one continuous recording.
struct JoinedAudio: @unchecked Sendable {
    let asset: AVAsset
    let starts: [Double]        // where each file begins, in seconds
    let duration: Double
    let titles: [String]

    static func make(from files: [(url: URL, name: String)]) async throws -> JoinedAudio {
        let whole = AVMutableComposition()
        var at = CMTime.zero
        var starts: [Double] = []
        var tagged: [String?] = []

        for file in files {
            // Precise timing keeps each file's captions lined up, and the files after it too.
            let asset = AVURLAsset(url: file.url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let source = try await asset.loadTracks(withMediaType: .audio).first else {
                throw Problem(name: file.name)
            }
            let range = try await source.load(.timeRange)
            guard let track = whole.mutableTrack(compatibleWith: source)
                    ?? whole.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw Problem(name: file.name)
            }
            try track.insertTimeRange(range, of: source, at: at)
            starts.append(at.seconds)
            at = CMTimeAdd(at, range.duration)
            tagged.append(await title(of: asset))
        }
        return JoinedAudio(asset: whole, starts: starts, duration: at.seconds,
                           titles: pickTitles(tagged: tagged, names: files.map(\.name)))
    }

    private static func title(of asset: AVURLAsset) async -> String? {
        guard let tags = try? await asset.load(.commonMetadata),
              let first = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierTitle).first
        else { return nil }
        return try? await first.load(.stringValue)
    }

    /// Titles stored in the files, unless some are missing or repeated (often the book's own title).
    static func pickTitles(tagged: [String?], names: [String]) -> [String] {
        let real = tagged.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return real.count == names.count && Set(real).count == names.count ? real : names
    }

    struct Problem: LocalizedError {
        let name: String
        var errorDescription: String? { "“\(name)” has no audio that can be played." }
    }
}
