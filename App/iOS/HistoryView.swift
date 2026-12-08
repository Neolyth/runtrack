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
    @EnvironmentObject private var strava: StravaService
    let run: RunSummary
    @State private var trackPoints: [TrackPoint] = []
    @State private var route: [CLLocationCoordinate2D] = []
    @State private var routeLoaded = false
    @State private var splits: [Split] = []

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
                if !splits.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Splits")
                            .font(.headline)
                        let slowest = splits.map(\.seconds).max() ?? 1
                        ForEach(splits, id: \.kilometer) { split in
                            HStack(spacing: 8) {
                                Text("\(split.kilometer)")
                                    .frame(width: 28, alignment: .trailing)
                                    .foregroundStyle(.secondary)
                                // Faster kilometers get longer bars.
                                GeometryReader { proxy in
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(.tint)
                                        .frame(width: proxy.size.width * min(1, (slowest / max(split.seconds, 1)) * 0.6))
                                }
                                .frame(height: 10)
                                Text(split.pace.formatted)
                                    .monospacedDigit()
                                    .frame(width: 52, alignment: .trailing)
                            }
                            .font(.subheadline)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if strava.isConnected && routeLoaded {
                    stravaSection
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
            let locations = await health.route(for: run.id)
            route = locations.map(\.coordinate)
            trackPoints = locations.map {
                TrackPoint(timestamp: $0.timestamp, latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, altitude: $0.altitude, horizontalAccuracy: $0.horizontalAccuracy)
            }
            splits = RunStats.splits(for: trackPoints)
            routeLoaded = true
        }
    }

    @ViewBuilder
    private var stravaSection: some View {
        switch strava.uploads[run.id] {
        case .uploading:
            ProgressView("Uploading to Strava")
        case .uploaded(let activityID):
            if let activityID, let url = URL(string: "https://www.strava.com/activities/\(activityID)") {
                Link(destination: url) {
                    Label("View on Strava", systemImage: "checkmark.circle.fill")
                }
            } else {
                Label("Sent to Strava", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case .failed(let message):
            VStack(spacing: 8) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                uploadButton(title: "Try again")
            }
        case nil:
            uploadButton(title: "Upload to Strava")
        }
    }

    private func uploadButton(title: String) -> some View {
        Button {
            Task {
                let heartRates = await health.heartRates(for: run.id)
                await strava.upload(run: run, points: trackPoints, heartRates: heartRates)
            }
        } label: {
            Label(title, systemImage: "arrow.up.circle")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}
