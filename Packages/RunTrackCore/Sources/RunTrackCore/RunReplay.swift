import Foundation

/// A finished run that can be played back: where the runner was, and how they were doing,
/// at any moment of the run. Time is moving time, so the dot does not stand still at pauses.
public struct RunReplay: Sendable {
    /// One moment of the run.
    public struct Frame: Equatable, Sendable {
        public var position: GeoPoint
        /// Moving seconds since the start.
        public var seconds: Double
        /// Meters since the start.
        public var meters: Double
        /// How much of the drawn line lies behind the runner, 0 to 1.
        public var lineFraction: Double
        /// Smoothed height, meters above sea level.
        public var elevation: Double
        /// Pace around this moment; nil while standing still.
        public var pace: Pace?
        public var heartRate: Double?
        /// The way the course goes here, in degrees from north. Looks a little back and ahead, so
        /// GPS jitter does not shake a camera that follows it.
        public var heading: Double
    }

    public let profile: TrackProfile
    /// Heart rate at each point of the profile, when there was a reading close by.
    private let heartRates: [Double?]

    /// Nil when the track is too short to show.
    public init?(profile: TrackProfile, heartRates: [HeartRateSample] = []) {
        guard !profile.isEmpty, profile.movingSeconds > 0 else { return nil }
        self.profile = profile
        self.heartRates = Self.match(heartRates.sorted { $0.timestamp < $1.timestamp }, to: profile.dates)
    }

    /// Moving seconds of the whole run.
    public var duration: Double { profile.movingSeconds }

    /// How long playing the whole run takes at normal speed: longer runs take longer, but never
    /// so long that it gets boring.
    public var playbackSeconds: Double {
        min(90, max(25, profile.distanceMeters / 1000 * 6))
    }

    public func frame(at time: Double) -> Frame {
        let seconds = min(duration, max(0, time))
        let (i, fraction) = locate(seconds)
        let j = min(i + 1, profile.points.count - 1)
        func between(_ values: [Double]) -> Double { values[i] + (values[j] - values[i]) * fraction }
        let meters = between(profile.distances)
        return Frame(
            position: Self.mix(profile.points[i], profile.points[j], fraction),
            seconds: seconds,
            meters: meters,
            lineFraction: meters / profile.distanceMeters,
            elevation: between(profile.elevations),
            pace: pace(around: seconds),
            heartRate: heartRates[fraction < 0.5 ? i : j],
            heading: heading(atDistance: meters)
        )
    }

    /// Heights at `count` evenly spaced moments, for the outline behind the time slider.
    public func elevations(count: Int) -> [Double] {
        guard count > 1 else { return [] }
        return (0..<count).map { step in
            let (i, fraction) = locate(duration * Double(step) / Double(count - 1))
            let j = min(i + 1, profile.elevations.count - 1)
            return profile.elevations[i] + (profile.elevations[j] - profile.elevations[i]) * fraction
        }
    }

    // MARK: Lookups

    /// The last point at or before a moment, and how far on the way to the next point it is.
    private func locate(_ seconds: Double) -> (index: Int, fraction: Double) {
        let times = profile.times
        var low = 0, high = times.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if times[mid] <= seconds { low = mid } else { high = mid - 1 }
        }
        guard low < times.count - 1 else { return (low, 0) }
        let span = times[low + 1] - times[low]
        return (low, span > 0 ? min(1, max(0, (seconds - times[low]) / span)) : 0)
    }

    private func meters(at seconds: Double) -> Double {
        let (i, fraction) = locate(min(duration, max(0, seconds)))
        let j = min(i + 1, profile.distances.count - 1)
        return profile.distances[i] + (profile.distances[j] - profile.distances[i]) * fraction
    }

    /// Measured over half a minute: from one fix to the next, pace jumps around too much to read.
    private func pace(around seconds: Double) -> Pace? {
        let from = max(0, seconds - 15), to = min(duration, seconds + 15)
        let covered = meters(at: to) - meters(at: from)
        guard to > from, covered / (to - from) > 0.5 else { return nil }
        return Pace(meters: covered, seconds: to - from)
    }

    private func position(atDistance meters: Double) -> GeoPoint {
        let i = profile.index(atDistance: meters)
        guard i < profile.points.count - 1 else { return profile.points[i] }
        let span = profile.distances[i + 1] - profile.distances[i]
        return Self.mix(profile.points[i], profile.points[i + 1], span > 0 ? min(1, max(0, (meters - profile.distances[i]) / span)) : 0)
    }

    private func heading(atDistance meters: Double) -> Double {
        let behind = position(atDistance: max(0, meters - 40))
        let ahead = position(atDistance: min(profile.distanceMeters, meters + 80))
        return behind.bearing(to: ahead)
    }

    private static func mix(_ a: GeoPoint, _ b: GeoPoint, _ fraction: Double) -> GeoPoint {
        GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * fraction,
                 longitude: a.longitude + (b.longitude - a.longitude) * fraction)
    }

    /// The reading closest in time to each date, if there is one within a minute.
    private static func match(_ samples: [HeartRateSample], to dates: [Date]) -> [Double?] {
        guard !samples.isEmpty else { return dates.map { _ in nil } }
        var k = 0
        return dates.map { date in
            while k + 1 < samples.count,
                  abs(samples[k + 1].timestamp.timeIntervalSince(date)) <= abs(samples[k].timestamp.timeIntervalSince(date)) { k += 1 }
            return abs(samples[k].timestamp.timeIntervalSince(date)) <= 60 ? samples[k].beatsPerMinute : nil
        }
    }
}

/// Where a camera that follows the runner looks. It swings after the runner instead of copying
/// every turn at once, which would make the viewer seasick.
public struct ChaseCamera: Equatable, Sendable {
    public private(set) var center: GeoPoint
    public private(set) var heading: Double

    public init(at frame: RunReplay.Frame) {
        center = frame.position
        heading = frame.heading
    }

    /// - Parameter seconds: real time since the last update.
    public mutating func follow(_ frame: RunReplay.Frame, seconds: Double) {
        guard seconds > 0 else { return }
        let move = 1 - exp(-seconds / 0.25), turn = 1 - exp(-seconds / 0.9)
        center.latitude += (frame.position.latitude - center.latitude) * move
        center.longitude += (frame.position.longitude - center.longitude) * move
        // The short way round: from 350 to 10 degrees is 20 degrees, not 340.
        let difference = (frame.heading - heading + 540).truncatingRemainder(dividingBy: 360) - 180
        heading = (heading + difference * turn + 360).truncatingRemainder(dividingBy: 360)
    }
}
