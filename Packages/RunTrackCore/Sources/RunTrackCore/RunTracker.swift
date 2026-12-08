import Foundation

/// A completed kilometer.
public struct Split: Codable, Equatable, Sendable {
    /// 1 for the first kilometer.
    public let kilometer: Int
    /// Moving time spent on this kilometer, in seconds.
    public let seconds: Double

    public var pace: Pace { Pace(secondsPerKilometer: seconds) }
}

/// Turns a stream of GPS fixes into distance, moving time, splits and climb.
///
/// The tracker owns no clock and no location hardware, so it behaves the same in
/// tests as on a device. Callers pass the time of each event.
public struct RunTracker: Sendable {
    public enum State: Equatable, Sendable { case idle, running, paused, finished }

    /// Fixes less certain than this many meters are ignored.
    public var maxHorizontalAccuracy: Double = 30
    /// Jumps faster than this many meters per second are treated as GPS glitches.
    public var maxSpeed: Double = 12
    /// Altitude has to change by at least this much before it counts as climb.
    public var climbThreshold: Double = 3

    public private(set) var state: State = .idle
    public private(set) var startDate: Date?
    public private(set) var endDate: Date?
    public private(set) var distanceMeters: Double = 0
    public private(set) var elevationGainMeters: Double = 0
    public private(set) var splits: [Split] = []
    /// Accepted fixes, in order.
    public private(set) var points: [TrackPoint] = []
    /// When the runner paused and resumed, for saving alongside the workout.
    public private(set) var pauses: [DateInterval] = []

    private var accumulatedSeconds: Double = 0
    private var segmentStart: Date?
    private var pauseStart: Date?
    private var lastPoint: TrackPoint?
    private var climbReference: Double?
    private var lastSplitElapsed: Double = 0

    public init() {}

    public mutating func start(at date: Date) {
        guard state == .idle else { return }
        state = .running
        startDate = date
        segmentStart = date
    }

    public mutating func pause(at date: Date) {
        guard state == .running, let segmentStart else { return }
        accumulatedSeconds += max(0, date.timeIntervalSince(segmentStart))
        self.segmentStart = nil
        pauseStart = date
        // The next fix after resuming must not bridge the gap.
        lastPoint = nil
        state = .paused
    }

    public mutating func resume(at date: Date) {
        guard state == .paused else { return }
        if let pauseStart {
            pauses.append(DateInterval(start: pauseStart, end: max(pauseStart, date)))
        }
        pauseStart = nil
        segmentStart = date
        state = .running
    }

    public mutating func finish(at date: Date) {
        switch state {
        case .running: pause(at: date); pauseStart = nil
        case .paused:
            if let pauseStart { pauses.append(DateInterval(start: pauseStart, end: max(pauseStart, date))) }
            pauseStart = nil
        case .idle, .finished: return
        }
        endDate = date
        state = .finished
    }

    /// Moving time in seconds, excluding pauses.
    public func elapsed(at date: Date) -> Double {
        guard let segmentStart else { return accumulatedSeconds }
        return accumulatedSeconds + max(0, date.timeIntervalSince(segmentStart))
    }

    public func averagePace(at date: Date) -> Pace? {
        guard distanceMeters >= 10 else { return nil }
        return Pace(meters: distanceMeters, seconds: elapsed(at: date))
    }

    /// Feeds one GPS fix. Returns true when the fix was used.
    @discardableResult
    public mutating func add(_ point: TrackPoint) -> Bool {
        guard state == .running else { return false }
        guard point.horizontalAccuracy >= 0, point.horizontalAccuracy <= maxHorizontalAccuracy else { return false }

        guard let previous = lastPoint else {
            lastPoint = point
            climbReference = climbReference ?? point.altitude
            points.append(point)
            return true
        }

        let seconds = point.timestamp.timeIntervalSince(previous.timestamp)
        guard seconds > 0 else { return false }
        let meters = previous.distance(to: point)
        guard meters / seconds <= maxSpeed else { return false }

        let elapsedBefore = elapsed(at: previous.timestamp)
        let elapsedAfter = elapsed(at: point.timestamp)
        let distanceBefore = distanceMeters
        distanceMeters += meters

        // Record a split each time a whole kilometer is crossed, interpolating the moment.
        while meters > 0, distanceMeters >= Double(splits.count + 1) * 1000 {
            let boundary = Double(splits.count + 1) * 1000
            let fraction = (boundary - distanceBefore) / meters
            let crossing = elapsedBefore + (elapsedAfter - elapsedBefore) * fraction
            splits.append(Split(kilometer: splits.count + 1, seconds: crossing - lastSplitElapsed))
            lastSplitElapsed = crossing
        }

        if let reference = climbReference {
            let change = point.altitude - reference
            if change >= climbThreshold {
                elevationGainMeters += change
                climbReference = point.altitude
            } else if change <= -climbThreshold {
                climbReference = point.altitude
            }
        }

        lastPoint = point
        points.append(point)
        return true
    }
}
