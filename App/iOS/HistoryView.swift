import MapKit
import RunTrackCore
import SwiftUI

/// Every run in Apple Health, newest first.
struct HistoryView: View {
    @EnvironmentObject private var health: HealthService

    var body: some View {
        NavigationStack {
            Group {
                if health.runs.isEmpty {
                    ContentUnavailableView(
                        "No runs yet",
                        systemImage: "figure.run",
                        description: Text(health.isLoading ? "Loading from Apple Health" : "Runs you record here or on your Apple Watch appear in this list. If you already have runs in Apple Health, allow RunTrack to read them in the Health app.")
                    )
                } else {
                    List(health.runs) { run in
                        NavigationLink(value: run.id) {
                            RunRow(run: run)
                        }
                    }
                }
            }
            .navigationTitle("History")
            .navigationDestination(for: UUID.self) { id in
                if let run = health.runs.first(where: { $0.id == id }) {
                    RunDetailView(run: run)
                }
            }
            .refreshable { await health.reloadRuns() }
        }
    }
}

private struct RunRow: View {
    let run: RunSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(run.startDate.formatted(date: .abbreviated, time: .shortened))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                Text("\(RunFormat.kilometers(run.distanceMeters)) km")
                    .font(.headline)
                Spacer()
                Text(RunFormat.duration(run.duration))
                    .monospacedDigit()
                Text("\(RunFormat.pace(run.pace)) /km")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct RunDetailView: View {
    @EnvironmentObject private var health: HealthService
    let run: RunSummary
    @State private var route: [CLLocationCoordinate2D] = []
    @State private var routeLoaded = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if route.count > 1 {
                    Map(interactionModes: [.pan, .zoom]) {
                        MapPolyline(coordinates: route)
                            .stroke(.tint, lineWidth: 4)
                    }
                    .frame(height: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                } else if routeLoaded {
                    Text("No route was recorded for this run.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .frame(height: 280)
                }

                HStack(alignment: .top) {
                    StatView(title: "Distance", value: RunFormat.kilometers(run.distanceMeters), unit: "km")
                    StatView(title: "Time", value: RunFormat.duration(run.duration), unit: nil)
                    StatView(title: "Avg pace", value: RunFormat.pace(run.pace), unit: "/km")
                }
                HStack(alignment: .top) {
                    StatView(title: "Avg heart rate", value: run.averageHeartRate.map { String(Int($0.rounded())) } ?? "–", unit: "bpm")
                    StatView(title: "Energy", value: run.activeEnergyKilocalories.map { String(Int($0.rounded())) } ?? "–", unit: "kcal")
                }
                if !run.sourceName.isEmpty {
                    Text("Recorded by \(run.sourceName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(run.startDate.formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            route = await health.route(for: run.id)
            routeLoaded = true
        }
    }
}
