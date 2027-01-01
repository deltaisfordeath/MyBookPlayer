import SwiftUI

/// One model's index of a book, as the script wrote it.
struct IndexRun: Identifiable, Decodable, Equatable {
    struct Entry: Decodable, Equatable {
        let start: Double
        let kind: String
        let title: String
    }

    let id: String
    let model: String
    let made: Double
    let seconds: Double
    let entries: [Entry]
    var sent: Int?
    var received: Int?
    var cost: Double?

    var chapters: Int { entries.filter { $0.kind == "chapter" }.count }
    var scenes: Int { entries.count - chapters }

    var details: String {
        var parts = ["\(chapters) chapters, \(scenes) scenes", "took \(Queue.clock(seconds))"]
        if let sent, let received { parts.append("\((sent + received).formatted()) tokens") }
        if let cost { parts.append("would be about \(cost.formatted(.currency(code: "USD").precision(.fractionLength(2...3)))) on the API") }
        return parts.joined(separator: "\n")
    }
}

/// The indexes made for a book, side by side.
struct CompareView: View {
    let book: FinishedBook
    @EnvironmentObject private var queue: Queue
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let chosen = queue.chosenIndex(for: book)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Indexes for \(book.name)")
                    .font(.title2)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            Text("The one in use is what gets shared with the iPhone app.")
                .foregroundStyle(.secondary)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(queue.indexes(for: book)) { run in
                        column(run, inUse: run.id == chosen?.id && run.made == chosen?.made)
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 760, minHeight: 560)
    }

    private func column(_ run: IndexRun, inUse: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(run.model)
                .font(.headline)
            Text(run.details)
                .font(.callout)
                .foregroundStyle(.secondary)
            if inUse {
                Label("In use", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Use This One") { queue.use(run, for: book) }
            }
            List {
                ForEach(Array(run.entries.enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .firstTextBaseline) {
                        Text(Queue.clock(entry.start))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 64, alignment: .trailing)
                        Text(entry.title)
                            .fontWeight(entry.kind == "chapter" ? .bold : .regular)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .frame(width: 350)
    }
}
