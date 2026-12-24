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
    /// The steps grouped into repeats, to show "2/6" instead of a long list.
    public let outline: SessionOutline
    /// The steps already run, with their time and distance.
    public private(set) var recorded: [RecordedStep] = []
    private var stepStartDate: Date?
    private var isClosed = false

    public init(steps: [WorkoutStep]) {
        self.steps = steps
        outline = SessionOutline(steps: steps)
        isFinished = steps.isEmpty
    }

    public var current: WorkoutStep? { isFinished ? nil : steps[index] }
    public var next: WorkoutStep? { index + 1 < steps.count && !isFinished ? steps[index + 1] : nil }

    /// Which repeat the runner is on, or nil when the current step is not repeated.
    public var repeatPosition: SessionOutline.Position? {
        guard !isFinished, outline.positions.indices.contains(index), outline.positions[index].repeats > 1 else { return nil }
        return outline.positions[index]
    }

    /// Share of the current repeat done, 0 to 1, with all its steps counted alike.
    public func repeatShare(elapsed: Double, meters: Double) -> Double {
        guard let here = repeatPosition else { return 0 }
        let count = outline.positions.filter { $0.block == here.block && $0.rep == here.rep }.count
        return (Double(here.step) + progress(elapsed: elapsed, meters: meters)) / Double(max(1, count))
    }

    /// The current step's name without its number: "Fast", not "Rep 2 of 6".
    public var currentLabel: String { isFinished ? "" : outline.label(at: index) ?? steps[index].label }
    public var nextLabel: String? { next.map { outline.label(at: index + 1) ?? $0.label } }

    /// The effort just finished, while the runner recovers from it.
    public var lastEffort: RecordedStep? {
        guard current?.kind == .recover, let last = recorded.last, last.step.kind == .run else { return nil }
        return last
    }

    /// Moves on when the current step is complete. Returns true when the step changed,
    /// so the caller can tap the runner's wrist.
    @discardableResult
    public mutating func update(elapsed: Double, meters: Double, at date: Date = Date()) -> Bool {
        guard let step = current else { return false }
        if stepStartDate == nil { stepStartDate = date }
        let done: Bool
        if let target = step.meters {
            done = meters - stepStartMeters >= target
        } else if let target = step.seconds {
            done = elapsed - stepStartSeconds >= target
        } else {
            done = false
        }
        guard done else { return false }
        record(elapsed: elapsed, meters: meters, completed: true, at: date)
        moveOn(elapsed: elapsed, meters: meters, at: date)
        return true
    }

    /// Ends the current step now, for example when the runner skips it.
    public mutating func advance(elapsed: Double, meters: Double, at date: Date = Date()) {
        guard !isFinished else { return }
        record(elapsed: elapsed, meters: meters, completed: progress(elapsed: elapsed, meters: meters) >= 0.95, at: date)
        moveOn(elapsed: elapsed, meters: meters, at: date)
    }

    /// Notes the step the runner was on when the run ended. Call once, at the end.
    public mutating func closeOut(elapsed: Double, meters: Double, at date: Date = Date()) {
        guard !isFinished, !isClosed else { return }
        isClosed = true
        let share = progress(elapsed: elapsed, meters: meters)
        // A few steps into the next part are not part of the session.
        if share >= 0.05 { record(elapsed: elapsed, meters: meters, completed: share >= 0.95, at: date) }
    }

    private mutating func record(elapsed: Double, meters: Double, completed: Bool, at date: Date) {
        guard steps.indices.contains(index), outline.positions.indices.contains(index) else { return }
        var step = steps[index]
        step.label = currentLabel
        recorded.append(RecordedStep(step: step, position: outline.positions[index], seconds: max(0, elapsed - stepStartSeconds),
                                     meters: max(0, meters - stepStartMeters), completed: completed,
                                     start: min(stepStartDate ?? date, date), end: date))
    }

    private mutating func moveOn(elapsed: Double, meters: Double, at date: Date) {
        stepStartDate = date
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
