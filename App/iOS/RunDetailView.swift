import Charts
import CoreLocation
import MapKit
import RunTrackCore
import SwiftUI

/// Everything about one run: route, numbers, splits, heart rate.
struct RunDetailView: View {
    @EnvironmentObject private var health: HealthService
    @EnvironmentObject private var strava: StravaService
    @EnvironmentObject private var records: RecordsStore
    let run: RunSummary

    @State private var route: [CLLocationCoordinate2D] = []
    @State private var trackPoints: [TrackPoint] = []
    @State private var splits: [Split] = []
    @State private var heartRates: [HeartRateSample] = []
    @State private var climb: Double?
    @State private var loaded = false
    @State private var profile: TrackProfile?
    @State private var makingSegment = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                map

                VStack(alignment: .leading, spacing: 2) {
                    Text(RunFormat.title(for: run.startDate))
                        .font(.title.bold())
                    Text(run.startDate.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                LazyVGrid(columns: columns, spacing: 12) {
                    StatTile(icon: "ruler", tint: Theme.blue, title: String(localized: "Distance"), value: RunFormat.kilometers(run.distanceMeters), unit: "km")
                    StatTile(icon: "stopwatch", tint: Theme.teal, title: String(localized: "Time"), value: RunFormat.duration(run.duration))
                    StatTile(icon: "speedometer", tint: Theme.blue, title: String(localized: "Pace"), value: RunFormat.pace(run.pace), unit: "/km")
                    StatTile(icon: "heart.fill", tint: Theme.heart, title: String(localized: "Heart rate"), value: run.averageHeartRate.map { String(Int($0.rounded())) } ?? "–", unit: "bpm")
                    StatTile(icon: "flame.fill", tint: Theme.energy, title: String(localized: "Energy"), value: run.activeEnergyKilocalories.map { String(Int($0.rounded())) } ?? "–", unit: "kcal")
                    StatTile(icon: "mountain.2.fill", tint: Theme.climb, title: String(localized: "Climb"), value: climb.map { String(Int($0.rounded())) } ?? "–", unit: "m")
                }

                let achievements = records.book(for: health.runs).achievements(for: run.id)
                if !achievements.isEmpty {
                    SectionTitle(text: String(localized: "Achievements"))
                    RunAchievementsCard(achievements: achievements)
                }

                if !splits.isEmpty {
                    SectionTitle(text: String(localized: "Splits"), detail: String(localized: "pace per km"))
                    SplitsCard(splits: splits)
                }

                if heartRates.count > 1 {
                    SectionTitle(text: String(localized: "Heart rate"), detail: run.averageHeartRate.map { String(localized: "avg \(Int($0.rounded())) bpm") })
                    HeartRateCard(samples: heartRates, start: run.startDate, average: run.averageHeartRate)
                }

                if let profile, !profile.isEmpty {
                    SectionTitle(text: String(localized: "Hills"))
                    HillsCard(profile: profile)
                    if profile.distanceMeters >= 300 {
                        Button {
                            makingSegment = true
                        } label: {
                            Label("Make a segment", systemImage: "flag.checkered")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.roundedRectangle(radius: 14))
                    }
                }

                if strava.isConnected && loaded {
                    stravaSection
                }

                if !run.sourceName.isEmpty {
                    Text("Recorded by \(run.sourceName)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 24)
        }
        .background(Theme.background)
        .navigationTitle(run.startDate.formatted(date: .abbreviated, time: .omitted))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $makingSegment) {
            if let profile { MakeSegmentSheet(profile: profile) }
        }
        .task {
            let locations = await health.route(for: run.id)
            route = locations.map(\.coordinate)
            trackPoints = locations.map(\.trackPoint)
            splits = RunStats.splits(for: trackPoints)
            climb = trackPoints.isEmpty ? nil : RunStats.elevationGain(for: trackPoints)
            let points = trackPoints, measured = run.distanceMeters
            profile = await Task.detached { TrackProfile(track: points, measuredDistance: measured) }.value
            // The same smoothed climb as the hills card, so the two numbers agree.
            if let profile, !profile.isEmpty { climb = profile.gainMeters }
            heartRates = await health.heartRates(for: run.id)
            loaded = true
        }
    }

    @ViewBuilder
    private var map: some View {
        if route.count > 1 {
            Map(interactionModes: [.pan, .zoom]) {
                MapPolyline(coordinates: route)
                    .stroke(Theme.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                if let first = route.first {
                    Annotation("Start", coordinate: first) {
                        Circle()
                            .fill(Theme.teal)
                            .stroke(.white, lineWidth: 3)
                            .frame(width: 16, height: 16)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else if loaded {
            Label("No route was recorded for this run.", systemImage: "map")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .card()
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .frame(height: 260)
                .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder
    private var stravaSection: some View {
        switch strava.uploads[run.id] {
        case .uploading:
            ProgressView("Uploading to Strava")
                .frame(maxWidth: .infinity)
                .card()
        case .uploaded(let activityID):
            if let activityID, let url = URL(string: "https://www.strava.com/activities/\(activityID)") {
                Link(destination: url) {
                    Label("View on Strava", systemImage: "checkmark.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .card()
            } else {
                Label("Sent to Strava", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity)
                    .card()
            }
        case .failed(let message):
            VStack(spacing: 10) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                uploadButton(title: "Try again")
            }
            .frame(maxWidth: .infinity)
            .card()
        case nil:
            uploadButton(title: "Upload to Strava")
        }
    }

    private func uploadButton(title: LocalizedStringKey) -> some View {
        Button {
            Task { await strava.upload(run: run, points: trackPoints, heartRates: heartRates) }
        } label: {
            Label(title, systemImage: "arrow.up.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.roundedRectangle(radius: 14))
    }
}

/// One bar per kilometer. Faster kilometers get longer bars, the fastest is highlighted.
private struct SplitsCard: View {
    let splits: [Split]

    var body: some View {
        let fastest = splits.map(\.seconds).min() ?? 1
        let slowest = splits.map(\.seconds).max() ?? 1
        VStack(spacing: 8) {
            ForEach(splits, id: \.kilometer) { split in
                // Map pace onto 45% to 100% of the width so differences are visible.
                let spread = max(slowest - fastest, 1)
                let fraction = 1 - 0.55 * (split.seconds - fastest) / spread
                HStack(spacing: 10) {
                    Text(verbatim: "\(split.kilometer)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 24, alignment: .trailing)
                    GeometryReader { proxy in
                        Capsule()
                            .fill(split.seconds == fastest ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.blue.opacity(0.35)))
                            .frame(width: max(8, proxy.size.width * fraction))
                    }
                    .frame(height: 12)
                    Text(split.pace.formatted)
                        .font(.subheadline.weight(split.seconds == fastest ? .bold : .regular).monospacedDigit())
                        .frame(width: 48, alignment: .trailing)
                }
            }
        }
        .card()
    }
}

private struct HeartRateCard: View {
    let samples: [HeartRateSample]
    let start: Date
    let average: Double?

    /// At most a couple of hundred points: plenty for a phone-width chart.
    private var points: [HeartRateSample] {
        let step = max(1, samples.count / 200)
        return stride(from: 0, to: samples.count, by: step).map { samples[$0] }
    }

    var body: some View {
        let points = points
        let low = (points.map(\.beatsPerMinute).min() ?? 100) - 8
        let high = (points.map(\.beatsPerMinute).max() ?? 180) + 8
        Chart {
            ForEach(points, id: \.timestamp) { sample in
                let minutes = sample.timestamp.timeIntervalSince(start) / 60
                AreaMark(x: .value("Minute", minutes), yStart: .value("Low", low), yEnd: .value("Heart rate", sample.beatsPerMinute))
                    .foregroundStyle(LinearGradient(colors: [Theme.heart.opacity(0.28), Theme.heart.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Minute", minutes), y: .value("Heart rate", sample.beatsPerMinute))
                    .foregroundStyle(Theme.heart)
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
            }
            if let average {
                RuleMark(y: .value("Average", average))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartYScale(domain: low...high)
        .chartXAxisLabel("minutes")
        .frame(height: 170)
        .card()
    }
}
