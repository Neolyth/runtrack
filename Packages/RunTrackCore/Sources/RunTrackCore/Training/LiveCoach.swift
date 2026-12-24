import Foundation

/// The voice of the coach during a run: what the next step is, whether the pace or heart rate
/// fits the session, and each kilometer's split. It returns sentences; the app speaks them.
public struct LiveCoach: Sendable {
    public struct Options: Codable, Equatable, Sendable {
        public var steps: Bool
        public var pace: Bool
        public var heartRate: Bool
        public var splits: Bool
        /// Reminders to take a gel or drink on longer runs.
        public var fuel: Bool

        public init(steps: Bool = true, pace: Bool = true, heartRate: Bool = true, splits: Bool = true, fuel: Bool = true) {
            self.steps = steps
            self.pace = pace
            self.heartRate = heartRate
            self.splits = splits
            self.fuel = fuel
        }

        private enum CodingKeys: String, CodingKey { case steps, pace, heartRate, splits, fuel }

        /// Choices saved before a setting existed keep the others and turn the new one on.
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            steps = try c.decodeIfPresent(Bool.self, forKey: .steps) ?? true
            pace = try c.decodeIfPresent(Bool.self, forKey: .pace) ?? true
            heartRate = try c.decodeIfPresent(Bool.self, forKey: .heartRate) ?? true
            splits = try c.decodeIfPresent(Bool.self, forKey: .splits) ?? true
            fuel = try c.decodeIfPresent(Bool.self, forKey: .fuel) ?? true
        }
    }

    public var options: Options
    public let sessionKind: SessionKind?
    public let sessionTitle: String?
    /// The planned length, to say how much is left after each kilometer.
    public let plannedMeters: Double?
    public let maxHeartRate: Double?
    /// When to take gels on this run, for a plan session. Nil on a free run.
    public let fuelPlan: FuelPlan?
    /// How many fuel reminders were given, so the Watch can tap the wrist and show it.
    public private(set) var fuelCues = 0

    private var fuel: FuelReminder
    private var samples: [Sample] = []
    private var nextKilometer = 1
    private var lastKilometerTime: Double = 0
    private var lastCue: Double = -1000
    private var lastPaceCue: Double = -1000
    private var paceWarned = false
    private var lastHeartRateCue: Double = -1000
    private var heartRateHighSince: Double?
    private var countdownStep: Int?

    private struct Sample: Sendable { var t: Double; var m: Double }

    public init(session: PlannedSession?, maxHeartRate: Double?, options: Options = Options()) {
        self.options = options
        sessionKind = session?.kind
        sessionTitle = session?.title
        plannedMeters = session.map { $0.distanceKm * 1000 }
        self.maxHeartRate = maxHeartRate.flatMap { $0 >= 120 && $0 <= 230 ? $0 : nil }
        fuelPlan = session.map(FuelPlan.init(session:))
        fuel = FuelReminder(plan: fuelPlan)
    }

    /// The heart rate an easy step should stay under.
    public var easyLimit: Double? { maxHeartRate.map { ($0 * 0.80).rounded() } }
    /// The top of the threshold zone.
    public var thresholdLimit: Double? { maxHeartRate.map { ($0 * 0.92).rounded() } }

    /// What to say as the run begins.
    public mutating func start(guide: SessionGuide?) -> [String] {
        guard options.steps, let step = guide?.current else { return [] }
        lastCue = 0
        let intro = sessionTitle.map { L10n.tr("Today: %@.", $0) } ?? ""
        return [[intro, Self.announcement(step)].filter { !$0.isEmpty }.joined(separator: " ")]
    }

    /// Call about once a second while running. `stepChanged` is what `SessionGuide.update` returned.
    public mutating func update(elapsed t: Double, meters m: Double, heartRate: Double?, guide: SessionGuide?, stepChanged: Bool) -> [String] {
        samples.append(Sample(t: t, m: m))
        samples.removeAll { t - $0.t > 60 }
        var cues: [String] = []

        if stepChanged, let guide {
            resetStepState()
            if options.pace, let line = guide.recorded.last.flatMap(Self.repeatFeedback) { cues.append(line) }
            if options.steps {
                cues.append(guide.isFinished ? Self.completeText : guide.current.map(Self.announcement) ?? "")
            }
        }

        if let split = splitCue(t: t, m: m, guide: guide) { cues.append(split) }

        if !stepChanged, let guide, let step = guide.current {
            if let countdown = countdownCue(step: step, guide: guide, t: t, m: m) { cues.append(countdown) }
            if cues.isEmpty, let pace = paceCue(step: step, guide: guide, t: t, m: m) { cues.append(pace) }
            if cues.isEmpty, let heart = heartRateCue(step: step, t: t, heartRate: heartRate) { cues.append(heart) }
        }

        // Fuel waits for a quiet moment, so it is not lost in a step change or a countdown,
        // and for the end of a fast repeat, unless that takes more than 8 minutes.
        let hardStep = guide?.current?.kind == .run && (sessionKind?.isQuality ?? false)
        if options.fuel, cues.isEmpty, t - lastCue >= 5, let due = fuel.nextDue, t >= due,
           !hardStep || t - due >= 480, let line = fuel.cue(at: t) {
            cues.append(line)
            fuelCues += 1
        }

        cues.removeAll { $0.isEmpty }
        if !cues.isEmpty { lastCue = t }
        return cues
    }

    private mutating func resetStepState() {
        paceWarned = false
        lastPaceCue = -1000
        heartRateHighSince = nil
        countdownStep = nil
    }

    // MARK: Kilometers

    private mutating func splitCue(t: Double, m: Double, guide: SessionGuide?) -> String? {
        guard m >= Double(nextKilometer) * 1000 else { return nil }
        var text: String?
        while m >= Double(nextKilometer) * 1000 {
            let mark = Double(nextKilometer) * 1000
            let at = crossingTime(of: mark, now: t, meters: m)
            let split = at - lastKilometerTime
            lastKilometerTime = at
            // During a fast repeat the runner listens to the step, not the kilometers.
            let busy = guide?.current?.kind == .run && (sessionKind?.isQuality ?? false)
            if options.splits && !busy && split > 60 {
                var line = L10n.tr("Kilometer %@: %@. Average %@.", "\(nextKilometer)", Self.spokenTime(split), Self.spokenTime(at / (mark / 1000)))
                if let planned = plannedMeters, planned - mark >= 300 {
                    line += " " + L10n.tr("%@ to go.", Self.spokenDistance(planned - mark))
                }
                text = line
            }
            nextKilometer += 1
        }
        return text
    }

    /// When the runner passed a distance, from the recent samples.
    private func crossingTime(of mark: Double, now t: Double, meters m: Double) -> Double {
        guard let before = samples.last(where: { $0.m < mark }), m > before.m else { return t }
        return before.t + (t - before.t) * (mark - before.m) / (m - before.m)
    }

    // MARK: Steps

    private mutating func countdownCue(step: WorkoutStep, guide: SessionGuide, t: Double, m: Double) -> String? {
        guard options.steps, countdownStep != guide.index else { return nil }
        if step.kind == .run, let target = step.meters, target >= 400 {
            if target - (m - guide.stepStartMeters) <= 100 {
                countdownStep = guide.index
                return L10n.tr("100 meters to go.")
            }
        } else if let target = step.seconds, target >= 30 {
            let left = target - (t - guide.stepStartSeconds)
            if left <= 10 {
                countdownStep = guide.index
                if step.kind == .recover, let next = guide.next {
                    return L10n.tr("Get ready: %@ in 10 seconds.", next.label)
                }
                return step.kind == .run ? L10n.tr("10 seconds.") : nil
            }
        }
        return nil
    }

    // MARK: Pace

    private mutating func paceCue(step: WorkoutStep, guide: SessionGuide, t: Double, m: Double) -> String? {
        guard options.pace, step.kind != .recover, let range = step.pace,
              t - guide.stepStartSeconds >= 45, m - guide.stepStartMeters >= 200, t - lastCue >= 15,
              let pace = rollingPace() else { return nil }
        let quality = (sessionKind?.isQuality ?? false) || sessionKind == .race
        let gap: Double = quality ? 45 : 75
        let tooFast = pace < range.fast - 8
        let tooSlow = pace > range.slow + 8 && step.kind == .run && quality
        let target = Self.spokenTime((range.fast + range.slow) / 2)
        if tooFast || tooSlow {
            guard t - lastPaceCue >= gap else { return nil }
            lastPaceCue = t
            paceWarned = true
            return tooFast
                ? L10n.tr("A bit fast: %@ per kilometer. Ease off to about %@.", Self.spokenTime(pace), target)
                : L10n.tr("A bit slow: %@ per kilometer. Pick it up to about %@.", Self.spokenTime(pace), target)
        }
        if paceWarned, range.contains(pace) {
            paceWarned = false
            lastPaceCue = t
            return L10n.tr("Good, that's the pace.")
        }
        return nil
    }

    /// Pace over the last 20 to 60 seconds, in seconds per kilometer.
    func rollingPace() -> Double? {
        guard let last = samples.last, let first = samples.first(where: { last.t - $0.t <= 40 }),
              last.t - first.t >= 20, last.m - first.m >= 60 else { return nil }
        return (last.t - first.t) / (last.m - first.m) * 1000
    }

    // MARK: Heart rate

    private mutating func heartRateCue(step: WorkoutStep, t: Double, heartRate: Double?) -> String? {
        guard options.heartRate, let hr = heartRate, hr > 0, let kind = sessionKind else { return nil }
        let easyDay: Set<SessionKind> = [.easy, .long, .shakeout, .strides]
        let limit: Double?
        var easy = true
        switch step.kind {
        case .warmup, .cooldown:
            limit = easyLimit
        case .run where easyDay.contains(kind):
            limit = easyLimit
        case .run where kind == .threshold || kind == .tempo:
            limit = thresholdLimit
            easy = false
        default:
            limit = nil
        }
        guard let limit, hr > limit else {
            heartRateHighSince = nil
            return nil
        }
        let since = heartRateHighSince ?? t
        heartRateHighSince = since
        guard t - since >= 20, t - lastHeartRateCue >= 90, t - lastCue >= 10 else { return nil }
        lastHeartRateCue = t
        return easy
            ? L10n.tr("Heart rate %@, above your easy limit of %@. Slow down a little.", "\(Int(hr))", "\(Int(limit))")
            : L10n.tr("Heart rate %@, above your threshold zone. Ease off a little.", "\(Int(hr))")
    }

    // MARK: Words

    public static var completeText: String { L10n.tr("Session complete. Well done!") }

    /// "4 minutes 52 per kilometer, right on pace.", after a repeat.
    static func repeatFeedback(_ done: RecordedStep) -> String? {
        guard done.position.repeats > 1, done.step.kind == .run, let pace = done.pace?.secondsPerKilometer else { return nil }
        let spoken = spokenTime(pace)
        switch done.verdict {
        case .onPace: return L10n.tr("%@ per kilometer, right on pace.", spoken)
        case .tooFast: return L10n.tr("%@ per kilometer, a bit fast.", spoken)
        case .tooSlow: return L10n.tr("%@ per kilometer, a bit slow.", spoken)
        case .none: return nil
        }
    }

    /// "Rep 2 of 3, 1 kilometer. Target pace about 4 minutes 55."
    public static func announcement(_ step: WorkoutStep) -> String {
        let length = step.meters.map(spokenDistance) ?? step.seconds.map(spokenTime) ?? ""
        if step.kind == .recover { return L10n.tr("Recover, %@.", length) }
        var text = L10n.tr("%@, %@.", step.label, length)
        if let pace = step.pace { text += " " + L10n.tr("Target pace about %@.", spokenTime((pace.fast + pace.slow) / 2)) }
        return text
    }

    /// "5 minutes 42", "45 seconds". Paces are said the same way.
    public static func spokenTime(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let m = total / 60, s = total % 60
        if m == 0 { return L10n.tr("%@ seconds", "\(s)") }
        if s == 0 { return m == 1 ? L10n.tr("1 minute") : L10n.tr("%@ minutes", "\(m)") }
        return m == 1 ? L10n.tr("1 minute %@", "\(s)") : L10n.tr("%@ minutes %@", "\(m)", "\(s)")
    }

    /// "400 meters", "1 kilometer", "2.5 kilometers".
    public static func spokenDistance(_ meters: Double) -> String {
        if meters < 1000 {
            let rounded = meters >= 200 ? (meters / 50).rounded() * 50 : (meters / 10).rounded() * 10
            return L10n.tr("%@ meters", "\(Int(rounded))")
        }
        let km = (meters / 100).rounded() / 10
        if km == 1 { return L10n.tr("1 kilometer") }
        let number = km == km.rounded() ? "\(Int(km))" : String(format: "%.1f", locale: Locale(identifier: AppLanguage.current == .german ? "de_DE" : "en_US"), km)
        return L10n.tr("%@ kilometers", number)
    }
}

/// The highest heart rate the runner reaches, for heart rate cues.
public enum HeartRateLimits {
    /// From age (Tanaka: 208 − 0.7 × age) when known, otherwise from the hardest recent runs.
    /// Nil when there is nothing to go on.
    public static func estimatedMax(age: Int?, runs: [RunSummary], now: Date = Date()) -> Double? {
        let observed = runs
            .filter { now.timeIntervalSince($0.startDate) < 180 * 86_400 && $0.distanceMeters >= 3000 }
            .compactMap(\.averageHeartRate)
            .max()
            .map { $0 / 0.90 }
        if let age, age >= 10, age <= 90 {
            let formula = 208 - 0.7 * Double(age)
            return max(formula, min(observed ?? 0, formula + 10)).rounded()
        }
        guard let observed, observed >= 150 else { return nil }
        return min(210, observed).rounded()
    }
}
