import Foundation

/// What the lock screen and Dynamic Island show of a run in progress.
///
/// The app sends one of these to the system every few seconds. The clock is sent as the moment
/// it would have started, so it keeps ticking on screen between two updates.
public struct LiveRunSnapshot: Codable, Hashable, Sendable {
    public enum Phase: String, Codable, Hashable, Sendable { case running, paused, finished }

    /// The step of a plan session the runner is on.
    public struct Step: Codable, Hashable, Sendable {
        public var label: String
        /// Which repeat this is, when the step is repeated.
        public var rep: Int?
        public var repeats: Int?
        /// Share done, 0 to 1: of the current repeat, or of the step when it is not repeated.
        public var share: Double
        /// "350 m left" or "0:45 left".
        public var remaining: String
        /// When a timed step ends, so it can count down by itself. Nil while paused.
        public var endsAt: Date?

        public init(label: String, rep: Int? = nil, repeats: Int? = nil, share: Double, remaining: String, endsAt: Date? = nil) {
            self.label = label
            self.rep = rep
            self.repeats = repeats
            self.share = share
            self.remaining = remaining
            self.endsAt = endsAt
        }
    }

    /// Where to go on a planned route.
    public struct Direction: Codable, Hashable, Sendable {
        public var headline: String
        public var symbolName: String
        /// Degrees clockwise to turn the symbol.
        public var rotation: Double
        /// Meters to the turn, or to the route while away from it.
        public var meters: Double?
        /// Off the route or not on it yet.
        public var isAwayFromRoute: Bool

        /// Close enough to matter more than the session step.
        public var isUrgent: Bool { isAwayFromRoute || (meters ?? .infinity) <= 200 }

        public init(headline: String, symbolName: String, rotation: Double = 0, meters: Double?, isAwayFromRoute: Bool = false) {
            self.headline = headline
            self.symbolName = symbolName
            self.rotation = rotation
            self.meters = meters
            self.isAwayFromRoute = isAwayFromRoute
        }
    }

    public var phase: Phase
    public var distanceMeters: Double
    /// Moving time at the moment of this snapshot.
    public var elapsedSeconds: Double
    /// When the clock would have started if there had been no pauses.
    public var clockStart: Date
    /// Seconds per kilometer.
    public var averagePace: Double?
    public var lastSplit: Double?
    public var step: Step?
    public var direction: Direction?

    public init(phase: Phase, distanceMeters: Double, elapsedSeconds: Double, at date: Date, averagePace: Double? = nil,
                lastSplit: Double? = nil, step: Step? = nil, direction: Direction? = nil) {
        self.phase = phase
        self.distanceMeters = distanceMeters
        self.elapsedSeconds = elapsedSeconds
        clockStart = date.addingTimeInterval(-elapsedSeconds)
        self.averagePace = averagePace
        self.lastSplit = lastSplit
        self.step = step
        self.direction = direction
    }

    public init(tracker: RunTracker, guide: SessionGuide?, guidance: GuidanceStatus?, at date: Date) {
        let elapsed = tracker.elapsed(at: date), meters = tracker.distanceMeters
        let phase: Phase
        switch tracker.state {
        case .running: phase = .running
        case .paused: phase = .paused
        case .idle, .finished: phase = .finished
        }
        self.init(phase: phase, distanceMeters: meters, elapsedSeconds: elapsed, at: date,
                  averagePace: tracker.averagePace(at: date)?.secondsPerKilometer, lastSplit: tracker.splits.last?.seconds)
        // A finished run shows its totals only.
        guard phase != .finished else { return }

        if let guide, let current = guide.current {
            let here = guide.repeatPosition
            var endsAt: Date?
            if phase == .running, current.meters == nil, let target = current.seconds {
                endsAt = date.addingTimeInterval(max(0, target - (elapsed - guide.stepStartSeconds)))
            }
            step = Step(label: guide.currentLabel, rep: here?.rep, repeats: here?.repeats,
                        share: here == nil ? guide.progress(elapsed: elapsed, meters: meters) : guide.repeatShare(elapsed: elapsed, meters: meters),
                        remaining: guide.remainingText(elapsed: elapsed, meters: meters), endsAt: endsAt)
        }
        if let guidance, !guidance.isFinished, !guidance.isFreeRunning {
            let away = guidance.isOffRoute || guidance.isApproaching
            direction = Direction(headline: guidance.headline, symbolName: guidance.symbolName, rotation: guidance.arrowRotation,
                                  meters: away ? guidance.metersFromRoute : guidance.metersToNextTurn, isAwayFromRoute: away)
        }
    }

    /// The direction to show, when it matters more than the session step.
    public var shownDirection: Direction? {
        guard let direction else { return nil }
        return step == nil || direction.isUrgent ? direction : nil
    }

    /// Whether to send this snapshot when `previous` is on screen since `seconds`. Changes the
    /// runner is waiting for go out at once; distance and pace every few seconds, to save battery.
    public func shouldReplace(_ previous: LiveRunSnapshot, after seconds: Double) -> Bool {
        if phase != previous.phase { return true }
        if step?.label != previous.step?.label || step?.rep != previous.step?.rep { return true }
        if direction?.headline != previous.direction?.headline || direction?.symbolName != previous.direction?.symbolName { return true }
        // Nothing moves while paused, but the screen must know the app is still there.
        if phase != .running { return seconds >= 60 }
        let nearTurn = (direction?.meters ?? .infinity) < 100
        return seconds >= (nearTurn ? 2 : 5)
    }
}
