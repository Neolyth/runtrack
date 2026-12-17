import Foundation

/// Follows a structured session during a run: which step the runner is on, how much
/// of it is left, and whether they are on pace. Steps end by distance or by time.
public struct SessionGuide: Equatable, Sendable {
    public let steps: [WorkoutStep]
    public private(set) var index = 0
    /// Moving time and distance when the current step began.
    public private(set) var stepStartSeconds: Double = 0
    public private(set) var stepStartMeters: Double = 0
    public private(set) var isFinished = false

    public init(steps: [WorkoutStep]) {
        self.steps = steps
        isFinished = steps.isEmpty
    }

    public var current: WorkoutStep? { isFinished ? nil : steps[index] }
    public var next: WorkoutStep? { index + 1 < steps.count && !isFinished ? steps[index + 1] : nil }

    /// Moves on when the current step is complete. Returns true when the step changed,
    /// so the caller can tap the runner's wrist.
    @discardableResult
    public mutating func update(elapsed: Double, meters: Double) -> Bool {
        guard let step = current else { return false }
        let done: Bool
        if let target = step.meters {
            done = meters - stepStartMeters >= target
        } else if let target = step.seconds {
            done = elapsed - stepStartSeconds >= target
        } else {
            done = false
        }
        guard done else { return false }
        advance(elapsed: elapsed, meters: meters)
        return true
    }

    /// Ends the current step now, for example when the runner skips it.
    public mutating func advance(elapsed: Double, meters: Double) {
        guard !isFinished else { return }
        if index + 1 < steps.count {
            index += 1
        } else {
            isFinished = true
        }
        stepStartSeconds = elapsed
        stepStartMeters = meters
    }

    /// "350 m left" or "0:45 left".
    public func remainingText(elapsed: Double, meters: Double) -> String {
        guard let step = current else { return "" }
        if let target = step.meters {
            let left = max(0, target - (meters - stepStartMeters))
            return left >= 1000 ? L10n.tr("%@ km left", String(format: "%.2f", locale: Locale.current, left / 1000)) : L10n.tr("%@ m left", "\(Int(left.rounded()))")
        }
        if let target = step.seconds {
            return L10n.tr("%@ left", "\(RunFormat.duration(max(0, target - (elapsed - stepStartSeconds))))")
        }
        return ""
    }

    /// Share of the current step done, 0 to 1.
    public func progress(elapsed: Double, meters: Double) -> Double {
        guard let step = current else { return 1 }
        if let target = step.meters, target > 0 { return min(1, max(0, (meters - stepStartMeters) / target)) }
        if let target = step.seconds, target > 0 { return min(1, max(0, (elapsed - stepStartSeconds) / target)) }
        return 0
    }

    /// Average pace of the current step so far, once there is enough of it to mean something.
    public func stepPace(elapsed: Double, meters: Double) -> Pace? {
        let distance = meters - stepStartMeters
        guard distance >= 50 else { return nil }
        return Pace(meters: distance, seconds: elapsed - stepStartSeconds)
    }

    public enum PaceFeedback: Equatable, Sendable { case onPace, tooFast, tooSlow, none }

    public func feedback(elapsed: Double, meters: Double) -> PaceFeedback {
        guard let range = current?.pace, let pace = stepPace(elapsed: elapsed, meters: meters)?.secondsPerKilometer else { return .none }
        if range.contains(pace) { return .onPace }
        return pace < range.fast ? .tooFast : .tooSlow
    }
}
