import Foundation
import RunTrackCore

/// Personal bests and segments. Every run's GPS track is read from Apple Health once and
/// measured (best 400 m to marathon, grade-adjusted pace, climbs, times on segments); the
/// results and the segments are kept as JSON in the app's own storage.
@MainActor
final class RecordsStore: ObservableObject {
    @Published private(set) var analyses: [UUID: RunAnalysis] = [:]
    @Published private(set) var segments: [Segment] = []
    /// Runs measured so far and runs to measure, while the app is going through them.
    @Published private(set) var progress: (done: Int, total: Int)?

    private struct Stored: Codable {
        var analyses: [UUID: RunAnalysis]
        var segments: [Segment]
        /// Climbs the runner deleted, so they are not found again.
        var removed: [Segment]
    }

    private var removed: [Segment] = []
    private var isWorking = false
    private var again: (runs: [RunSummary], routes: [Route], health: HealthService)?
    private let fileURL: URL

    init() {
        let folder = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        fileURL = folder.appendingPathComponent("records.json")
        if AppMode.isDemo { return }
        if let data = try? Data(contentsOf: fileURL), let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            analyses = stored.analyses
            segments = stored.segments
            removed = stored.removed
        }
    }

    /// The records of the runs in Health now.
    func book(for runs: [RunSummary]) -> RecordBook {
        RecordBook(analyses: analyses, segments: segments, runs: runs)
    }

    func segment(_ id: UUID) -> Segment? { segments.first { $0.id == id } }

    // MARK: Measuring runs

    /// Measures runs that are new, and checks older runs against new segments.
    /// Saved routes become segments too, so every run along a route is timed.
    func update(runs: [RunSummary], routes: [Route], health: HealthService) async {
        if isWorking {
            again = (runs, routes, health)
            return
        }
        isWorking = true
        defer {
            isWorking = false
            progress = nil
        }
        if AppMode.isDemo { await loadDemo(runs: runs, health: health); return }

        syncRouteSegments(routes)
        let todo = runs.filter { run in
            guard let analysis = analyses[run.id], analysis.version == RunAnalysis.currentVersion else { return true }
            return segments.contains { analysis.needsCheck(for: $0) }
        }
        if !todo.isEmpty { progress = (0, todo.count) }
        for (index, run) in todo.enumerated() {
            let track = await health.route(for: run.id).map(\.trackPoint)
            let known = segments + removed
            let previous = analyses[run.id]
            let result: (analysis: RunAnalysis, newClimbs: [Segment])
            if let previous, previous.version == RunAnalysis.currentVersion {
                let segmentsToCheck = segments.filter { previous.needsCheck(for: $0) }
                result = await Task.detached(priority: .utility) { () -> (analysis: RunAnalysis, newClimbs: [Segment]) in
                    var analysis = previous
                    RunAnalyzer.check(&analysis, profile: TrackProfile(track: track, measuredDistance: run.distanceMeters), against: segmentsToCheck)
                    return (analysis, [])
                }.value
            } else {
                result = await Task.detached(priority: .utility) { () -> (analysis: RunAnalysis, newClimbs: [Segment]) in
                    RunAnalyzer.analyze(run: run, track: track, segments: known)
                }.value
            }
            analyses[run.id] = result.analysis
            // A climb this run found is a new segment, and earlier runs may have gone up it too:
            // they are checked on the next pass.
            segments += result.newClimbs
            progress = (index + 1, todo.count)
            if index % 20 == 19 { save() }
        }
        save()

        // New climbs: time the runs measured before they were found.
        let needsAnotherPass = runs.contains { run in analyses[run.id].map { a in segments.contains { a.needsCheck(for: $0) } } ?? false }
        if let next = again {
            again = nil
            isWorking = false
            await update(runs: next.runs, routes: next.routes, health: next.health)
        } else if needsAnotherPass {
            isWorking = false
            await update(runs: runs, routes: routes, health: health)
        }
    }

    /// A stretch of a run the runner picked becomes a segment, and all runs nearby are timed on it.
    func addSegment(_ segment: Segment, runs: [RunSummary], routes: [Route], health: HealthService) async {
        segments.append(segment)
        save()
        await update(runs: runs, routes: routes, health: health)
    }

    func rename(_ segment: Segment, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = segments.firstIndex(where: { $0.id == segment.id }), !name.isEmpty else { return }
        segments[index].name = name
        save()
    }

    func delete(_ segment: Segment) {
        segments.removeAll { $0.id == segment.id }
        if segment.kind == .climb { removed.append(segment) }
        for id in analyses.keys { analyses[id]?.segmentEfforts[segment.id] = nil }
        save()
    }

    /// One segment per saved route; renamed along with the route.
    private func syncRouteSegments(_ routes: [Route]) {
        for route in routes {
            if let index = segments.firstIndex(where: { $0.routeID == route.id }) {
                if segments[index].name != route.name { segments[index].name = route.name }
            } else if !removed.contains(where: { $0.routeID == route.id }), let segment = Segment.from(route) {
                segments.append(segment)
            }
        }
    }

    private func save() {
        guard !AppMode.isDemo else { return }
        let stored = Stored(analyses: analyses, segments: segments, removed: removed)
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    // MARK: Demo

    private func loadDemo(runs: [RunSummary], health: HealthService) async {
        guard analyses.isEmpty, let latest = runs.first else { return }
        // A segment along the park loop: the first two kilometers of the latest run.
        let latestTrack = await health.route(for: latest.id).map(\.trackPoint)
        let profile = TrackProfile(track: latestTrack, measuredDistance: latest.distanceMeters)
        if let lake = Segment.from(profile, start: 600, end: 2000, name: String(localized: "Lakeside stretch"), kind: .custom) {
            segments = [lake]
        }
        for run in runs {
            let track = await health.route(for: run.id).map(\.trackPoint)
            analyses[run.id] = RunAnalyzer.analyze(run: run, track: track, segments: segments).analysis
        }
    }
}
