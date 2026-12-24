import Foundation

/// How much harder running uphill is, and how much downhill helps, compared with flat ground.
///
/// The curve follows the shape of lab measurements of the energy cost of running on slopes
/// (Minetti 2002), softened downhill the way real-world grade-adjusted pace models are
/// (Strava 2017): gentle downhills help most, around -9 % is the easiest grade, and steeper
/// downhills cost more again because the runner has to brake.
public enum GradeAdjustment {
    /// The effort of one meter at `grade` (0.05 = 5 % up), in flat meters. 1 on flat ground.
    public static func costFactor(grade: Double) -> Double {
        let percent = min(max(grade, -0.3), 0.3) * 100
        return max(0.8, 1 + 0.029 * percent + 0.0015 * percent * percent)
    }
}

/// A run's GPS track cleaned up and measured along its length: distance, moving time,
/// smoothed height, and the same distance in "flat meters" (grade-adjusted).
///
/// Everything that compares efforts (best 5 km, segments, grade-adjusted pace) works on this.
public struct TrackProfile: Sendable {
    public private(set) var points: [GeoPoint] = []
    /// Meters from the start to each point.
    public private(set) var distances: [Double] = []
    /// Moving seconds from the start to each point.
    public private(set) var times: [Double] = []
    /// When each point was recorded, pauses included.
    public private(set) var dates: [Date] = []
    /// Smoothed height of each point, meters.
    public private(set) var elevations: [Double] = []
    /// Grade-adjusted meters from the start to each point: what the same effort would have covered on flat ground.
    public private(set) var flatDistances: [Double] = []
    /// Climb in meters, from the smoothed heights.
    public private(set) var gainMeters: Double = 0
    public let startDate: Date?

    public var distanceMeters: Double { distances.last ?? 0 }
    public var movingSeconds: Double { times.last ?? 0 }
    public var flatDistanceMeters: Double { flatDistances.last ?? 0 }
    public var isEmpty: Bool { points.count < 2 || distanceMeters < 50 }

    /// Actual pace over the whole run.
    public var pace: Pace? { Pace(meters: distanceMeters, seconds: movingSeconds) }

    /// Grade-adjusted pace: the pace the same effort would have given on flat ground.
    public var flatPace: Pace? {
        guard distanceMeters > 0, flatDistanceMeters > 0 else { return nil }
        return Pace(meters: flatDistanceMeters, seconds: movingSeconds)
    }

    /// - Parameters:
    ///   - track: the recorded fixes, oldest first.
    ///   - measuredDistance: the run's distance as the watch measured it. GPS tends to come out a
    ///     little short or long; when it is within 10 %, the track is scaled to match, so that a
    ///     5.00 km run counts for the 5 km record.
    ///   - pauseGap: a gap between fixes longer than this, while standing still, is a pause.
    public init(track: [TrackPoint], measuredDistance: Double? = nil, pauseGap: Double = 10) {
        startDate = track.first?.timestamp
        var last: TrackPoint?
        var rawElevations: [Double] = []
        for point in track {
            guard point.horizontalAccuracy >= 0, point.horizontalAccuracy <= 30 else { continue }
            guard let previous = last else {
                last = point
                points.append(point.geoPoint)
                distances.append(0)
                times.append(0)
                dates.append(point.timestamp)
                rawElevations.append(point.altitude)
                continue
            }
            let seconds = point.timestamp.timeIntervalSince(previous.timestamp)
            guard seconds > 0 else { continue }
            let meters = previous.distance(to: point)
            // A jump faster than a sprinter is a GPS glitch.
            guard meters / seconds <= 12 else { continue }
            // A long gap without moving is a pause; a long gap while moving is lost GPS, and counts.
            let paused = seconds > pauseGap && meters / seconds < 1
            points.append(point.geoPoint)
            distances.append(distances[distances.count - 1] + meters)
            times.append(times[times.count - 1] + (paused ? 0 : seconds))
            dates.append(point.timestamp)
            rawElevations.append(point.altitude)
            last = point
        }
        if let measuredDistance, let total = distances.last, total > 0 {
            let ratio = measuredDistance / total
            if ratio > 0.9, ratio < 1.1, ratio != 1 { distances = distances.map { $0 * ratio } }
        }
        elevations = Self.smooth(rawElevations, by: distances, radius: 30)
        flatDistances = Self.flatDistances(distances: distances, elevations: elevations)
        gainMeters = Self.gain(elevations)
    }

    /// Moving seconds at a distance along the track, interpolated between fixes.
    public func time(atDistance meters: Double) -> Double { interpolate(times, at: meters) }

    /// Grade-adjusted meters at a distance along the track.
    public func flatDistance(atDistance meters: Double) -> Double { interpolate(flatDistances, at: meters) }

    /// Index of the last point at or before `meters`.
    public func index(atDistance meters: Double) -> Int {
        var low = 0, high = distances.count - 1
        guard high > 0 else { return 0 }
        while low < high {
            let mid = (low + high + 1) / 2
            if distances[mid] <= meters { low = mid } else { high = mid - 1 }
        }
        return low
    }

    private func interpolate(_ values: [Double], at meters: Double) -> Double {
        guard !distances.isEmpty else { return 0 }
        let i = index(atDistance: meters)
        guard i < distances.count - 1 else { return values[i] }
        let span = distances[i + 1] - distances[i]
        let fraction = span > 0 ? min(1, max(0, (meters - distances[i]) / span)) : 0
        return values[i] + (values[i + 1] - values[i]) * fraction
    }

    // MARK: Building

    /// Average of the heights within `radius` meters along the track: GPS heights jump by
    /// several meters from fix to fix, which would look like steep little hills.
    static func smooth(_ values: [Double], by distances: [Double], radius: Double) -> [Double] {
        guard values.count > 2 else { return values }
        var result = [Double](repeating: 0, count: values.count)
        var low = 0, high = 0, sum = 0.0
        for i in values.indices {
            while high < values.count, distances[high] <= distances[i] + radius { sum += values[high]; high += 1 }
            while distances[low] < distances[i] - radius { sum -= values[low]; low += 1 }
            result[i] = sum / Double(high - low)
        }
        return result
    }

    /// Grade is measured over stretches of at least 25 m, then each meter is weighted by its cost.
    static func flatDistances(distances: [Double], elevations: [Double]) -> [Double] {
        guard distances.count > 1 else { return distances }
        var result = [Double](repeating: 0, count: distances.count)
        var start = 0
        while start < distances.count - 1 {
            var end = start + 1
            while end < distances.count - 1, distances[end] - distances[start] < 25 { end += 1 }
            let run = distances[end] - distances[start]
            let factor = run > 0 ? GradeAdjustment.costFactor(grade: (elevations[end] - elevations[start]) / run) : 1
            for i in (start + 1)...end {
                result[i] = result[start] + (distances[i] - distances[start]) * factor
            }
            start = end
        }
        return result
    }

    static func gain(_ elevations: [Double], threshold: Double = 2) -> Double {
        guard var reference = elevations.first else { return 0 }
        var gain = 0.0
        for elevation in elevations {
            if elevation - reference >= threshold {
                gain += elevation - reference
                reference = elevation
            } else if elevation < reference {
                reference = elevation
            }
        }
        return gain
    }
}
