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
    @EnvironmentObject private var plans: PlanStore
    let run: RunSummary

    @State private var route: [CLLocationCoordinate2D] = []
    @State private var trackPoints: [TrackPoint] = []
    @State private var splits: [Split] = []
    @State private var heartRates: [HeartRateSample] = []
    @State private var climb: Double?
    @State private var loaded = false
    @State private var profile: TrackProfile?
    @State private var makingSegment = false
    @State private var effort: WorkoutEffort.Rating?
    @State private var estimatedEffort: Int?
    @State private var review: SessionReview?
    @State private var replay: RunReplay?
    @State private var playing: ReplayItem?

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

                // Right below the pace it explains, not at the end of the page where it is missed.
                if let profile, !profile.isEmpty {
                    SectionTitle(text: String(localized: "Hills"))
                    HillsCard(profile: profile)
                }

                if let review {
                    SectionTitle(text: review.sectionTitle, detail: review.targetText)
                    SessionReviewCard(review: review)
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

                if loaded && WorkoutEffort.isSupported && (effort != nil || estimatedEffort != nil) {
                    SectionTitle(text: String(localized: "Effort"), detail: String(localized: "for Training Load"))
                    EffortCard(rating: effort, estimate: estimatedEffort) { score in
                        try await health.saveEffort(score, for: run.id)
                        effort = WorkoutEffort.Rating(score: score, source: .runTrack)
                    }
                }

                if heartRates.count > 1 {
                    SectionTitle(text: String(localized: "Heart rate"), detail: run.averageHeartRate.map { String(localized: "avg \(Int($0.rounded())) bpm") })
                    HeartRateCard(samples: heartRates, start: run.startDate, average: run.averageHeartRate)
                }

                if let profile, !profile.isEmpty, profile.distanceMeters >= 300 {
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
        .fullScreenCover(item: $playing) { ReplayView(replay: $0.replay) }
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
            if let profile { replay = RunReplay(profile: profile, heartRates: heartRates) }
            if AppMode.isDemo, AppMode.screen.hasPrefix("replay") { playing = replay.map(ReplayItem.init) }
            let planned = plans.plan?.session(for: run.id, runs: health.runs, now: Date())
            review = await health.sessionReview(for: run, session: planned, track: trackPoints, heartRates: heartRates)
            effort = await health.effort(for: run.id)
            estimatedEffort = await health.estimatedEffort(for: run, heartRates: heartRates, maxHeartRate: CoachVoice.maxHeartRate,
                                                           thresholdPace: plans.plan?.paces.threshold.middle)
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
            .overlay(alignment: .bottomTrailing) {
                if let replay {
                    Button {
                        playing = ReplayItem(replay: replay)
                    } label: {
                        Label("Replay", systemImage: "play.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .background(Theme.gradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(12)
                }
            }
        } else if loaded {
            Label("No route was recorded for this run, so there is no climb or grade-adjusted pace.", systemImage: "map")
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

/// How hard the run was on Apple's 1–10 scale. Apple's Training Load counts only rated runs, so
/// RunTrack rates its own runs from heart rate; here the runner can change it, or rate a run
/// another app recorded.
private struct EffortCard: View {
    let rating: WorkoutEffort.Rating?
    let estimate: Int?
    let save: (Int) async throws -> Void

    @State private var score: Int = 5
    @State private var isSaving = false
    @State private var error: String?

    private var saved: Int? { rating?.score }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: "\(score)")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(verbatim: EffortScore.label(for: score))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(color)
                Spacer()
                Stepper("Effort", value: $score, in: 1...10)
                    .labelsHidden()
            }
            EffortBar(score: score, tint: color)
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
            if score != saved {
                Button {
                    isSaving = true
                    error = nil
                    Task {
                        do { try await save(score) } catch { self.error = error.localizedDescription }
                        isSaving = false
                    }
                } label: {
                    Group {
                        if isSaving { ProgressView() } else { Text(saved == nil ? "Save to Apple Health" : "Update in Apple Health") }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.roundedRectangle(radius: 14))
                .disabled(isSaving)
            }
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
        .card()
        .onAppear { score = saved ?? estimate ?? 5 }
        .onChange(of: rating) { _, new in if let new { score = new.score } }
    }

    private var color: Color {
        switch EffortScore.band(for: score) {
        case .easy: return Theme.teal
        case .moderate: return Theme.blue
        case .hard: return Theme.energy
        case .allOut: return Theme.heart
        }
    }

    private var note: String {
        let estimateText = estimate.map { String(localized: "RunTrack estimates \($0) from your heart rate and pace.") } ?? ""
        switch rating?.source {
        case .runTrack?:
            return String(localized: "Saved in Apple Health, so it counts towards Training Load.") + " " + estimateText
        case .other?:
            return String(localized: "Rated in the Fitness app.") + " " + estimateText
        case .apple?:
            return String(localized: "Estimated by Apple. You can set your own rating.")
        case nil:
            return String(localized: "Not rated yet, so Training Load does not count this run.") + " " + estimateText
        }
    }
}

/// Ten segments, filled up to the score.
private struct EffortBar: View {
    let score: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...10, id: \.self) { i in
                Capsule()
                    .fill(i <= score ? tint : Color.secondary.opacity(0.2))
                    .frame(height: 8)
            }
        }
        .accessibilityHidden(true)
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
