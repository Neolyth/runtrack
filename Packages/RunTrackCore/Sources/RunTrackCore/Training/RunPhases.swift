import Foundation

extension TrackProfile {
    /// Meters covered at a moment of the run, interpolated between fixes.
    public func distance(at date: Date) -> Double {
        guard let first = dates.first, let last = dates.last else { return 0 }
        if date <= first { return 0 }
        if date >= last { return distanceMeters }
        var low = 0, high = dates.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if dates[mid] <= date { low = mid } else { high = mid - 1 }
        }
        guard low < dates.count - 1 else { return distances[low] }
        let span = dates[low + 1].timeIntervalSince(dates[low])
        let share = span > 0 ? date.timeIntervalSince(dates[low]) / span : 0
        return distances[low] + (distances[low + 1] - distances[low]) * share
    }

    /// The moment a distance was passed.
    func date(atDistance meters: Double) -> Date {
        let i = index(atDistance: meters)
        guard i < distances.count - 1 else { return dates.last ?? Date.distantPast }
        let span = distances[i + 1] - distances[i]
        let share = span > 0 ? min(1, max(0, (meters - distances[i]) / span)) : 0
        return dates[i].addingTimeInterval(dates[i + 1].timeIntervalSince(dates[i]) * share)
    }

    /// Speed in m/s around each point, over about `window` moving seconds. Short enough to keep a
    /// 20 second stride visible, long enough to calm the GPS.
    func speeds(window: Double = 8) -> [Double] {
        guard times.count > 1 else { return [] }
        var low = 0, high = 0
        return times.indices.map { i in
            while times[i] - times[low] > window / 2 { low += 1 }
            while high < times.count - 1, times[high + 1] - times[i] <= window / 2 { high += 1 }
            // Sparse fixes: take the neighbors, so there is always a stretch to measure.
            let from = min(low, max(0, i - 1)), to = max(high, min(times.count - 1, i + 1))
            let seconds = times[to] - times[from]
            return seconds > 0 ? (distances[to] - distances[from]) / seconds : 0
        }
    }

    public struct PaceSample: Equatable, Sendable, Identifiable {
        public var meters: Double
        public var secondsPerKilometer: Double
        public var elevation: Double
        public var id: Double { meters }
    }

    /// Pace and height along the run, for a chart. Standing still counts as `slowest`.
    public func paceSamples(count: Int = 240, slowest: Double = 1200) -> [PaceSample] {
        guard !isEmpty, count > 1 else { return [] }
        let speeds = speeds()
        // No finer than 10 m, which is about what GPS can tell apart.
        let steps = max(2, min(count, Int(distanceMeters / 10)))
        return (0..<steps).map { step in
            let meters = distanceMeters * Double(step) / Double(steps - 1)
            let speed = speeds[index(atDistance: meters)]
            return PaceSample(meters: meters, secondsPerKilometer: speed > 0 ? min(slowest, 1000 / speed) : slowest, elevation: elevation(atDistance: meters))
        }
    }

    // MARK: Kilometers

    public struct KilometerSplit: Equatable, Sendable, Identifiable {
        /// 1 for the first kilometer.
        public var number: Int
        /// Less than 1000 for the last bit of the run.
        public var meters: Double
        public var seconds: Double
        /// Height at the end minus height at the start.
        public var elevationChange: Double
        public var averageHeartRate: Double?
        public var id: Int { number }
        public var pace: Pace? { Pace(meters: meters, seconds: seconds) }
        public var isWhole: Bool { meters >= 999 }
    }

    /// Every kilometer, and the rest at the end when it is at least 100 m.
    public func kilometerSplits(heartRates: [HeartRateSample] = []) -> [KilometerSplit] {
        guard !isEmpty else { return [] }
        var splits: [KilometerSplit] = []
        var start = 0.0
        while distanceMeters - start >= 100 {
            // A run of 4.999 km has five kilometers.
            let end = distanceMeters - start < 1005 ? distanceMeters : start + 1000
            splits.append(KilometerSplit(number: splits.count + 1, meters: end - start, seconds: time(atDistance: end) - time(atDistance: start),
                                         elevationChange: elevation(atDistance: end) - elevation(atDistance: start),
                                         averageHeartRate: heartRates.average(from: date(atDistance: start), to: date(atDistance: end))))
            start = end
        }
        return splits
    }
}

extension Array where Element == HeartRateSample {
    func average(from start: Date, to end: Date) -> Double? {
        let beats = filter { $0.timestamp >= start && $0.timestamp <= end }.map(\.beatsPerMinute)
        return beats.isEmpty ? nil : beats.reduce(0, +) / Double(beats.count)
    }
}

/// One part of a run (warm up, a repeat, a break, cool down) and where it lies on the track.
public struct RunPhase: Equatable, Sendable, Identifiable {
    public var id: Int
    public var step: RecordedStep
    /// Meters from the start of the run. Nil without a GPS track.
    public var range: ClosedRange<Double>?
    public var elevationChange: Double?

    public var isEffort: Bool { step.step.kind == .run && step.position.repeats > 1 }
}

extension SessionReview {
    /// Every part of the run in order, placed on the track.
    public func phases(on profile: TrackProfile?) -> [RunPhase] {
        steps.enumerated().map { index, step in
            guard let profile, !profile.isEmpty else { return RunPhase(id: index, step: step) }
            let from = profile.distance(at: step.start), to = max(from, profile.distance(at: step.end))
            return RunPhase(id: index, step: step, range: from...to,
                            elevationChange: profile.elevation(atDistance: to) - profile.elevation(atDistance: from))
        }
    }
}

/// Finds short fast parts in a run that has no saved steps: at least three stretches clearly
/// faster than the rest, like strides or sprints.
public enum FastParts {
    /// The run split into the easy part, each fast stretch, each break and the end. Nil when there are none.
    public static func find(in profile: TrackProfile, minSeconds: Double = 10, minMeters: Double = 40) -> [RecordedStep]? {
        guard !profile.isEmpty, profile.times.count > 60 else { return nil }
        let speeds = profile.speeds()
        // The usual speed of this run, each fix weighted by the time it stands for.
        var weighted: [(speed: Double, seconds: Double)] = []
        for i in 1..<speeds.count where speeds[i] > 1 { weighted.append((speeds[i], profile.times[i] - profile.times[i - 1])) }
        weighted.sort { $0.speed < $1.speed }
        let half = weighted.reduce(0) { $0 + $1.seconds } / 2
        var sum = 0.0
        guard let usual = weighted.first(where: { sum += $0.seconds; return sum >= half })?.speed else { return nil }

        var stretches: [(from: Int, to: Int)] = []
        var open: Int?
        for i in speeds.indices {
            if speeds[i] >= 1.3 * usual {
                if open == nil { open = i }
            } else if let from = open {
                // A dip of a few seconds does not end a stretch.
                if let last = stretches.last, profile.times[from] - profile.times[last.to] < 5 {
                    stretches[stretches.count - 1].to = i - 1
                } else {
                    stretches.append((from, i - 1))
                }
                open = nil
            }
        }
        if let from = open { stretches.append((from, speeds.count - 1)) }
        stretches.removeAll {
            profile.times[$0.to] - profile.times[$0.from] < minSeconds || profile.distances[$0.to] - profile.distances[$0.from] < minMeters
        }
        guard stretches.count >= 3 else { return nil }

        var steps: [RecordedStep] = []
        let add = { (kind: WorkoutStep.Kind, label: String, position: SessionOutline.Position, from: Int, to: Int) in
            guard to > from else { return }
            steps.append(RecordedStep(step: WorkoutStep(id: steps.count, kind: kind, label: label), position: position,
                                      seconds: profile.times[to] - profile.times[from], meters: profile.distances[to] - profile.distances[from],
                                      completed: true, start: profile.dates[from], end: profile.dates[to]))
        }
        let n = stretches.count
        add(.warmup, L10n.tr("Before"), .init(block: 0, rep: 1, repeats: 1, step: 0), 0, stretches[0].from)
        for (i, stretch) in stretches.enumerated() {
            add(.run, L10n.tr("Fast"), .init(block: 1, rep: i + 1, repeats: n, step: 0), stretch.from, stretch.to)
            if i < n - 1 { add(.recover, L10n.tr("Break"), .init(block: 1, rep: i + 1, repeats: n, step: 1), stretch.to, stretches[i + 1].from) }
        }
        add(.cooldown, L10n.tr("After"), .init(block: 2, rep: 1, repeats: 1, step: 0), stretches[n - 1].to, speeds.count - 1)
        return steps
    }
}
