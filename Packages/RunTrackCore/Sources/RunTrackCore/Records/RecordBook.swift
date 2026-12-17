import Foundation

/// What the app learned from one run's GPS track, kept so tracks need not be read again.
public struct RunAnalysis: Codable, Equatable, Sendable {
    /// Bump when the analysis changes, so old results are made again.
    public static let currentVersion = 1

    public var version: Int
    public var runID: UUID
    public var date: Date
    public var hasTrack: Bool
    public var distanceMeters: Double
    public var movingSeconds: Double
    /// Grade-adjusted meters (see `TrackProfile.flatDistances`).
    public var flatDistanceMeters: Double
    public var gainMeters: Double
    public var bounds: GeoBounds?
    /// Best effort per record distance, keyed by `EffortDistance.rawValue`.
    public var best: [Int: Effort]
    /// Best grade-adjusted effort per record distance.
    public var bestFlat: [Int: Effort]
    /// Times on segments, keyed by segment id.
    public var segmentEfforts: [UUID: [Effort]]
    /// Segments this run has been checked against.
    public var checkedSegments: Set<UUID>

    public var pace: Pace? { Pace(meters: distanceMeters, seconds: movingSeconds) }
    public var flatPace: Pace? { flatDistanceMeters > 0 ? Pace(meters: flatDistanceMeters, seconds: movingSeconds) : nil }

    /// A run without GPS (treadmill, indoor): nothing to measure, but remembered so it is not read again.
    public static func empty(runID: UUID, date: Date) -> RunAnalysis {
        RunAnalysis(version: currentVersion, runID: runID, date: date, hasTrack: false, distanceMeters: 0, movingSeconds: 0, flatDistanceMeters: 0, gainMeters: 0, bounds: nil, best: [:], bestFlat: [:], segmentEfforts: [:], checkedSegments: [])
    }

    /// Whether this run might go along a segment and has not been checked yet.
    public func needsCheck(for segment: Segment) -> Bool {
        guard hasTrack, !checkedSegments.contains(segment.id), let bounds, let other = segment.bounds else { return false }
        return bounds.expanded(by: 50).intersects(other)
    }
}

public enum RunAnalyzer {
    /// Measures a run: best efforts, grade-adjusted pace, times on the known segments,
    /// and new climbs that are not segments yet.
    public static func analyze(run: RunSummary, track: [TrackPoint], segments: [Segment]) -> (analysis: RunAnalysis, newClimbs: [Segment]) {
        let profile = TrackProfile(track: track, measuredDistance: run.distanceMeters > 0 ? run.distanceMeters : nil)
        guard !profile.isEmpty else { return (.empty(runID: run.id, date: run.startDate), []) }
        var analysis = RunAnalysis(
            version: RunAnalysis.currentVersion, runID: run.id, date: run.startDate, hasTrack: true,
            distanceMeters: profile.distanceMeters, movingSeconds: profile.movingSeconds,
            flatDistanceMeters: profile.flatDistanceMeters, gainMeters: profile.gainMeters,
            bounds: profile.bounds, best: [:], bestFlat: [:], segmentEfforts: [:], checkedSegments: []
        )
        for (distance, efforts) in profile.bestEfforts() {
            analysis.best[distance.rawValue] = efforts.actual
            analysis.bestFlat[distance.rawValue] = efforts.flat
        }
        var known = segments
        var newClimbs: [Segment] = []
        for climb in profile.climbs() {
            guard let segment = Segment.from(profile, start: climb.start, end: climb.end, name: climbName(for: climb, in: profile), kind: .climb),
                  !known.contains(where: { $0.isSame(as: segment) }) else { continue }
            newClimbs.append(segment)
            known.append(segment)
        }
        check(&analysis, profile: profile, against: known)
        return (analysis, newClimbs)
    }

    /// Times the run on segments it has not been checked against.
    public static func check(_ analysis: inout RunAnalysis, profile: TrackProfile, against segments: [Segment]) {
        for segment in segments where !analysis.checkedSegments.contains(segment.id) {
            let efforts = profile.efforts(on: segment)
            if !efforts.isEmpty { analysis.segmentEfforts[segment.id] = efforts }
            if let bounds = analysis.bounds, let other = segment.bounds, bounds.expanded(by: 50).intersects(other) {
                analysis.checkedSegments.insert(segment.id)
            }
        }
    }

    /// "Climb at km 3.2 · 450 m at 6 %", until the runner renames it.
    static func climbName(for climb: (start: Double, end: Double), in profile: TrackProfile) -> String {
        let length = climb.end - climb.start
        let grade = (profile.elevation(atDistance: climb.end) - profile.elevation(atDistance: climb.start)) / length
        return L10n.tr("Climb · %@ m at %@ %%", String(Int((length / 10).rounded() * 10)), String(Int((grade * 100).rounded())))
    }
}

/// One entry in a list of best times.
public struct RankedEffort: Equatable, Sendable, Identifiable {
    public var runID: UUID
    public var date: Date
    public var effort: Effort
    /// 1 = the best ever.
    public var rank: Int
    /// Place among the efforts made up to that day: 1 means it was a personal record when it was run.
    public var rankAtTheTime: Int

    public var id: String { "\(runID)-\(effort.startMeters)" }
}

/// Something a run achieved, for medals and "New personal record" cards.
public struct Achievement: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable, Hashable {
        case distance(EffortDistance)
        case segment(UUID)
    }

    public var kind: Kind
    public var title: String
    public var runID: UUID
    public var date: Date
    public var effort: Effort
    /// 1 = personal record when it was run, 2 and 3 = second and third best at the time.
    public var rankAtTheTime: Int
    /// How many seconds faster than the record before it, for a personal record.
    public var improvement: Double?
    /// The run's place in the list now.
    public var rank: Int

    public var id: String { "\(kind)-\(runID)-\(effort.startMeters)" }
    public var isRecord: Bool { rankAtTheTime == 1 }
}

/// All personal bests: per record distance and per segment, ranked, with grade-adjusted times.
public struct RecordBook: Sendable {
    public let analyses: [UUID: RunAnalysis]
    public let segments: [Segment]

    /// - Parameters:
    ///   - analyses: measured runs; those not in `runs` (deleted, or merged as duplicates) are left out.
    ///   - runs: the runs in Apple Health now. Nil keeps every analysis.
    public init(analyses: [UUID: RunAnalysis], segments: [Segment], runs: [RunSummary]? = nil) {
        if let runs {
            let ids = Set(runs.map(\.id))
            self.analyses = analyses.filter { ids.contains($0.key) }
        } else {
            self.analyses = analyses
        }
        self.segments = segments
    }

    /// Best first, one effort per run, at most `limit`.
    public func ranking(for distance: EffortDistance, flat: Bool = false, limit: Int = 10) -> [RankedEffort] {
        let efforts = analyses.values.compactMap { a -> (UUID, Date, Effort)? in
            (flat ? a.bestFlat : a.best)[distance.rawValue].map { (a.runID, a.date, $0) }
        }
        return Self.rank(efforts, flat: flat, limit: limit)
    }

    /// Best first, the best effort of each run on the segment.
    public func ranking(for segment: Segment, flat: Bool = false, limit: Int = 10) -> [RankedEffort] {
        let efforts = analyses.values.compactMap { a -> (UUID, Date, Effort)? in
            guard let list = a.segmentEfforts[segment.id] else { return nil }
            let best = list.min { (flat ? $0.flatSeconds : $0.seconds) < (flat ? $1.flatSeconds : $1.seconds) }
            return best.map { (a.runID, a.date, $0) }
        }
        return Self.rank(efforts, flat: flat, limit: limit)
    }

    /// How many times the runner has been timed on the segment.
    public func effortCount(on segment: Segment) -> Int {
        analyses.values.reduce(0) { $0 + ($1.segmentEfforts[segment.id]?.count ?? 0) }
    }

    /// Segments the runner has been timed on, most run first.
    public var activeSegments: [Segment] {
        segments.map { ($0, effortCount(on: $0)) }
            .filter { $0.1 > 0 }
            .sorted { ($0.1, $0.0.createdAt) > ($1.1, $1.0.createdAt) }
            .map(\.0)
    }

    /// Medals a run earned: top 3 at the time it was run, on every distance and segment.
    public func achievements(for runID: UUID) -> [Achievement] {
        achievements(for: [runID])
    }

    /// Personal records set since `date`, newest first. Records on the first ever effort
    /// are left out: everything is a record the first time.
    public func recentRecords(since date: Date) -> [Achievement] {
        let ids = Set(analyses.values.filter { $0.date >= date }.map(\.runID))
        guard !ids.isEmpty else { return [] }
        return achievements(for: ids)
            .filter { $0.isRecord && $0.improvement != nil }
            .sorted { $0.date > $1.date }
    }

    private func achievements(for runIDs: Set<UUID>) -> [Achievement] {
        var lists: [(Achievement.Kind, String, [RankedEffort])] = []
        for distance in EffortDistance.allCases where runIDs.contains(where: { analyses[$0]?.best[distance.rawValue] != nil }) {
            lists.append((.distance(distance), distance.title, ranking(for: distance, limit: .max)))
        }
        for segment in segments where runIDs.contains(where: { analyses[$0]?.segmentEfforts[segment.id] != nil }) {
            lists.append((.segment(segment.id), segment.name, ranking(for: segment, limit: .max)))
        }
        var result: [Achievement] = []
        for (kind, title, list) in lists {
            for entry in list where runIDs.contains(entry.runID) && entry.rankAtTheTime <= 3 {
                result.append(achievement(kind, title: title, entry: entry, in: list))
            }
        }
        return result.sorted { ($0.rankAtTheTime, $0.effort.meters) < ($1.rankAtTheTime, $1.effort.meters) }
    }

    /// Personal records set in the calendar year of `now`, counting only those that beat an earlier time.
    public func recordCount(inYearOf now: Date, calendar: Calendar = .current) -> Int {
        guard let year = calendar.dateInterval(of: .year, for: now) else { return 0 }
        return recentRecords(since: year.start).count
    }

    /// The run with the most climb.
    public var mostClimb: RunAnalysis? {
        analyses.values.filter(\.hasTrack).max { $0.gainMeters < $1.gainMeters }
    }

    /// Best grade-adjusted pace over a whole run of at least 5 km.
    public var fastestFlatRun: RunAnalysis? {
        analyses.values.filter { $0.hasTrack && $0.distanceMeters >= 5000 }
            .min { ($0.flatPace?.secondsPerKilometer ?? .infinity) < ($1.flatPace?.secondsPerKilometer ?? .infinity) }
    }

    // MARK: Ranking

    private func achievement(_ kind: Achievement.Kind, title: String, entry: RankedEffort, in list: [RankedEffort]) -> Achievement {
        var improvement: Double?
        if entry.rankAtTheTime == 1 {
            // The best time from before this run.
            let earlier = list.filter { $0.date < entry.date }.map(\.effort.seconds).min()
            improvement = earlier.map { $0 - entry.effort.seconds }
        }
        return Achievement(kind: kind, title: title, runID: entry.runID, date: entry.date, effort: entry.effort, rankAtTheTime: entry.rankAtTheTime, improvement: improvement, rank: entry.rank)
    }

    private static func rank(_ efforts: [(UUID, Date, Effort)], flat: Bool, limit: Int) -> [RankedEffort] {
        func time(_ e: Effort) -> Double { flat ? e.flatSeconds : e.seconds }
        // Place at the time: walk the efforts by date, keeping the earlier times sorted.
        var atTheTime: [UUID: Int] = [:]
        var earlier: [Double] = []
        for item in efforts.sorted(by: { $0.1 < $1.1 }) {
            let t = time(item.2)
            var low = 0, high = earlier.count
            while low < high { let mid = (low + high) / 2; if earlier[mid] <= t { low = mid + 1 } else { high = mid } }
            atTheTime[item.0] = low + 1
            earlier.insert(t, at: low)
        }
        let sorted = efforts.sorted { (time($0.2), $0.1) < (time($1.2), $1.1) }
        return sorted.prefix(limit).enumerated().map { index, item in
            RankedEffort(runID: item.0, date: item.1, effort: item.2, rank: index + 1, rankAtTheTime: atTheTime[item.0] ?? index + 1)
        }
    }
}
