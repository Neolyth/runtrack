import RunTrackCore
import SwiftUI

/// Every run in Apple Health, newest first, grouped by month.
/// On its own it has its own navigation; `embedded` inside the Progress tab it uses the
/// tab's, which then shows the run pages.
struct HistoryView: View {
    @EnvironmentObject private var health: HealthService
    @State private var path: [UUID] = []
    var embedded = false

    private struct Month: Identifiable {
        let start: Date
        let runs: [RunSummary]
        var id: Date { start }
        var distance: Double { runs.reduce(0) { $0 + $1.distanceMeters } }
    }

    private var months: [Month] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: health.runs) { run in
            calendar.dateInterval(of: .month, for: run.startDate)?.start ?? run.startDate
        }
        return grouped.map { Month(start: $0.key, runs: $0.value) }.sorted { $0.start > $1.start }
    }

    var body: some View {
        if embedded {
            list
        } else {
            NavigationStack(path: $path) {
                list
                    .navigationDestination(for: UUID.self) { id in
                        if let run = health.runs.first(where: { $0.id == id }) {
                            RunDetailView(run: run)
                        }
                    }
            }
        }
    }

    private var list: some View {
            Group {
                if health.runs.isEmpty {
                    ContentUnavailableView(
                        "No runs yet",
                        systemImage: "figure.run",
                        description: health.isLoading ? Text("Loading from Apple Health") : Text("Runs you record here or on your Apple Watch appear in this list. If you already have runs in Apple Health, allow RunTrack to read them in the Health app under Sharing.")
                    )
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) {
                            ForEach(months) { month in
                                SectionTitle(
                                    text: month.start.formatted(.dateTime.month(.wide).year()),
                                    detail: String(localized: "\(month.runs.count) runs · \(RunFormat.kilometersShort(month.distance)) km")
                                )
                                ForEach(month.runs) { run in
                                    NavigationLink(value: run.id) {
                                        RunCard(run: run, now: Date())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(Theme.background)
            .navigationTitle("History")
            .refreshable { await health.reloadRuns() }
    }
}
