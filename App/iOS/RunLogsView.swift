import SwiftUI

/// The diaries of recent runs (see `RunLog`), to share after a run where something went wrong.
struct RunLogsView: View {
    @State private var entries: [RunLog.Entry] = []

    var body: some View {
        List {
            Section {
                ForEach(entries) { entry in
                    ShareLink(item: entry.url) {
                        HStack(spacing: 12) {
                            Image(systemName: entry.isWatch ? "applewatch" : "iphone")
                                .foregroundStyle(Theme.teal)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.date, format: .dateTime.weekday(.wide).day().month().hour().minute())
                                    .foregroundStyle(.primary)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(entry.bytes), countStyle: .file))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "square.and.arrow.up")
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { RunLog.delete(entries[i]) }
                    entries = RunLog.all()
                }
            } footer: {
                Text("Each run keeps a log of GPS positions, spoken directions, route changes and audio problems. Tap a run to share its log, for example in your chat with Claude, when guidance did something odd. Logs from the Watch arrive here after the run. The last 20 runs are kept.")
            }
        }
        .overlay {
            if entries.isEmpty {
                ContentUnavailableView("No run logs yet", systemImage: "doc.text.magnifyingglass",
                                       description: Text("A log is kept for each run from now on."))
            }
        }
        .navigationTitle("Run logs")
        .onAppear { entries = RunLog.all() }
        .refreshable { entries = RunLog.all() }
    }
}
