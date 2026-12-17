import Foundation

/// The distances the app keeps personal bests for, like a race result list.
public enum EffortDistance: Int, Codable, CaseIterable, Comparable, Sendable, Identifiable {
    case meters400 = 400
    case kilometer = 1000
    case mile = 1609
    case k5 = 5000
    case k10 = 10000
    case k15 = 15000
    case half = 21097
    case k30 = 30000
    case marathon = 42195

    public var id: Int { rawValue }
    public var meters: Double {
        switch self {
        case .mile: return 1609.344
        case .half: return 21097.5
        default: return Double(rawValue)
        }
    }

    public var title: String {
        switch self {
        case .meters400: return L10n.tr("400 m")
        case .kilometer: return L10n.tr("1 km")
        case .mile: return L10n.tr("1 mile")
        case .k5: return L10n.tr("5 km")
        case .k10: return L10n.tr("10 km")
        case .k15: return L10n.tr("15 km")
        case .half: return L10n.tr("Half marathon")
        case .k30: return L10n.tr("30 km")
        case .marathon: return L10n.tr("Marathon")
        }
    }

    public static func < (a: EffortDistance, b: EffortDistance) -> Bool { a.rawValue < b.rawValue }
}

/// One timed stretch of a run.
public struct Effort: Codable, Equatable, Sendable {
    /// Where in the run it started, meters from the start.
    public var startMeters: Double
    public var meters: Double
    public var seconds: Double
    /// The time the same effort would have taken on flat ground (grade-adjusted).
    public var flatSeconds: Double

    public init(startMeters: Double, meters: Double, seconds: Double, flatSeconds: Double) {
        self.startMeters = startMeters
        self.meters = meters
        self.seconds = seconds
        self.flatSeconds = flatSeconds
    }

    public var pace: Pace? { Pace(meters: meters, seconds: seconds) }
    public var flatPace: Pace? { Pace(meters: meters, seconds: flatSeconds) }
}

extension TrackProfile {
    /// The effort between two distances along the track.
    public func effort(from start: Double, to end: Double) -> Effort? {
        guard end > start else { return nil }
        let seconds = time(atDistance: end) - time(atDistance: start)
        let flatMeters = flatDistance(atDistance: end) - flatDistance(atDistance: start)
        guard seconds > 0, flatMeters > 0 else { return nil }
        return Effort(startMeters: start, meters: end - start, seconds: seconds, flatSeconds: seconds * (end - start) / flatMeters)
    }

    /// The fastest stretch of exactly `meters` anywhere in the run, by actual time and by
    /// grade-adjusted time (which can be a different stretch, for example one with a hill in it).
    public func fastest(over meters: Double) -> (actual: Effort, flat: Effort)? {
        guard meters > 0, distanceMeters >= meters, distances.count > 1 else { return nil }
        var best: Effort?
        var bestFlat: Effort?
        // Every stretch that ends on a fix, plus the one that starts at the very beginning.
        for i in distances.indices where distances[i] >= meters {
            let end = distances[i]
            guard let effort = effort(from: end - meters, to: end) else { continue }
            if effort.seconds < (best?.seconds ?? .infinity) { best = effort }
            if effort.flatSeconds < (bestFlat?.flatSeconds ?? .infinity) { bestFlat = effort }
        }
        guard let best, let bestFlat else { return nil }
        return (best, bestFlat)
    }

    /// The best effort for every record distance the run is long enough for.
    public func bestEfforts() -> [EffortDistance: (actual: Effort, flat: Effort)] {
        var result: [EffortDistance: (actual: Effort, flat: Effort)] = [:]
        for distance in EffortDistance.allCases {
            if let efforts = fastest(over: distance.meters) { result[distance] = efforts }
        }
        return result
    }
}
