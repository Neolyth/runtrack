import Foundation

/// What the coach knows about the runner's training: which session every run was meant to be,
/// how much was planned, the phase of the plan and what comes next. Everything that judges runs
/// reads it, so that a slow run the coach asked for is not taken for lost fitness.
public struct CoachKnowledge: Sendable {
    /// Weeks of the current plan and of plans before it, oldest first.
    public let weeks: [PlanWeek]
    /// What the runner told the coach: illness, holidays, injuries, preferences.
    public let notes: [CoachNote]
    private let now: Date
    let calendar: Calendar
    private let sessionByRun: [UUID: PlannedSession]
    private let runBySession: [UUID: RunSummary]

    /// Nothing planned: every run speaks for itself.
    public static let none = CoachKnowledge(weeks: [], runs: [], now: .distantPast)

    public init(weeks: [PlanWeek], notes: [CoachNote] = [], runs: [RunSummary], now: Date, calendar: Calendar = .current) {
        self.weeks = weeks
        self.notes = notes
        self.now = now
        self.calendar = calendar
        let sessions = weeks.flatMap(\.sessions).sorted { $0.date < $1.date }
        guard let first = sessions.first?.date else {
            sessionByRun = [:]
            runBySession = [:]
            return
        }
        let since = first.addingTimeInterval(-2 * 86_400)
        runBySession = TrainingPlan.match(sessions, to: runs.filter { $0.startDate >= since && $0.startDate <= now }, calendar: calendar)
        var byRun: [UUID: PlannedSession] = [:]
        for session in sessions {
            if let run = runBySession[session.id] { byRun[run.id] = session }
        }
        sessionByRun = byRun
    }

    /// - Parameter earlier: weeks of plans before, when there is no plan now.
    public init(plan: TrainingPlan?, earlier: [PlanWeek] = [], notes: [CoachNote] = [], runs: [RunSummary], now: Date, calendar: Calendar = .current) {
        self.init(weeks: plan.map { ($0.pastWeeks ?? []) + $0.weeks } ?? earlier, notes: notes, runs: runs, now: now, calendar: calendar)
    }

    // MARK: Runs

    /// The session a run was meant to be. Nil for a run outside the plan.
    public func session(for runID: UUID) -> PlannedSession? { sessionByRun[runID] }

    /// The coach asked for this run to be slow.
    public func wasMeantEasy(_ runID: UUID) -> Bool { sessionByRun[runID]?.kind.isEasy ?? false }

    /// How many planned runs were done in a stretch of time, and how many of them were meant to be easy.
    public func plannedRuns(from start: Date, to end: Date) -> (easy: Int, all: Int) {
        let done = runBySession.filter { $0.value.startDate >= start && $0.value.startDate <= end }
        let easy = done.keys.filter { id in done[id].map { wasMeantEasy($0.id) } ?? false }
        return (easy.count, done.count)
    }

    /// Most of the planned runs of the last four weeks were meant to be easy. Nil when they were not.
    public var easyStretch: (easy: Int, all: Int)? {
        let recent = plannedRuns(from: now.addingTimeInterval(-28 * 86_400), to: now)
        return recent.all >= 3 && Double(recent.easy) >= 0.6 * Double(recent.all) ? recent : nil
    }

    /// When the coach took over: the first planned run, and the first one after a race or three weeks without any.
    var takeovers: [Date] {
        var starts: [Date] = []
        var last: Date?, afterRace = false
        for (id, run) in runBySession.sorted(by: { $0.value.startDate < $1.value.startDate }) {
            if last.map({ run.startDate.timeIntervalSince($0) > 21 * 86_400 }) ?? true || afterRace { starts.append(run.startDate) }
            last = run.startDate
            afterRace = sessionByRun[run.id]?.id == id && sessionByRun[run.id]?.kind == .race
        }
        return starts
    }

    // MARK: Distance

    /// Whether the plan reaches back at least this far.
    public func covers(since date: Date) -> Bool {
        weeks.lazy.flatMap(\.sessions).map(\.date).min().map { $0 <= date } ?? false
    }

    /// Meters the coach asked for in the last `days` days. Today counts once it was run.
    public func plannedMeters(lastDays days: Double) -> Double {
        let start = now.addingTimeInterval(-days * 86_400), today = calendar.startOfDay(for: now)
        return weeks.flatMap(\.sessions).filter { session in
            // A session that was run counts on the day of the run.
            if let run = runBySession[session.id] { return run.startDate >= start }
            return session.date >= start && session.date < today
        }.reduce(0) { $0 + $1.distanceKm * 1000 }
    }

    /// The runner ran about as far as the coach asked in the last `days` days.
    public func isAsPlanned(meters: Double, lastDays days: Double) -> Bool {
        let planned = plannedMeters(lastDays: days)
        return planned >= 3000 && meters >= planned * TrainingPlan.onTrackShare && meters <= planned * 1.15
    }

    // MARK: Now and next

    /// The plan week of today.
    public var currentWeek: PlanWeek? {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return nil }
        return weeks.last { calendar.isDate($0.startDate, inSameDayAs: start) }
    }

    /// The next session that is meant to be fast.
    public var nextFastSession: PlannedSession? {
        let today = calendar.startOfDay(for: now)
        return weeks.flatMap(\.sessions).filter { $0.kind.isQuality && $0.date >= today && runBySession[$0.id] == nil }
            .min { $0.date < $1.date }
    }

    /// A plan is running now.
    public var hasPlan: Bool { currentWeek != nil }

    /// The coach wants the runner to hold back now: easy weeks, a lighter week, or the days before the race.
    public var isHoldingBack: Bool {
        guard let week = currentWeek else { return false }
        return easyStretch != nil || week.isRecoveryWeek || week.phase == .taper || week.phase == .race
    }
}

extension SessionKind {
    /// Meant to be run slowly.
    public var isEasy: Bool {
        switch self {
        case .easy, .strides, .long, .shakeout: return true
        default: return false
        }
    }

    /// Fast parts with walking or jogging in between: the average pace and heart rate do not belong together.
    var mixesPaces: Bool {
        switch self {
        case .strides, .intervals, .threshold, .racePace: return true
        default: return false
        }
    }
}

extension TrainingPlan {
    /// The weeks behind the runner, to be kept when a new plan replaces this one. Without the steps.
    /// Today's session belongs to them once it was run.
    public func weeksBehind(runs: [RunSummary], now: Date, calendar: Calendar = .current) -> [PlanWeek] {
        let today = calendar.startOfDay(for: now)
        let done = Self.match(allSessions, to: runs, calendar: calendar)
        let old = ((pastWeeks ?? []) + weeks).compactMap { week -> PlanWeek? in
            var week = week
            week.sessions = week.sessions.filter { $0.date < today || (done[$0.id] != nil && $0.date <= now) }.map { session in
                var session = session
                session.steps = []
                return session
            }
            return week.sessions.isEmpty ? nil : week
        }
        return Array(old.suffix(60))
    }

    /// The fitness the plan stands on, for the Progress tab to agree with it. The number of the last
    /// weekly check is worked out again from the same runs, so that it knows what was asked of them.
    public func fitnessAnchor(runs: [RunSummary], knowledge: CoachKnowledge) -> (date: Date, vdot: Double)? {
        let date = assessment.assessedAt
        if assessment.calibrated != true, goal.recentRaceMeters == nil,
           let level = SpeedEvidence(runs: runs, knowledge: knowledge).level(at: date) {
            return (date, level.vdot * FitnessAssessor.trainingEffortAllowance)
        }
        return assessment.vdot.map { (date, $0) }
    }
}

/// How fast the runner has shown to be, from the best run of the last 8 weeks.
///
/// Easy runs say nothing about speed. The best run goes on counting while the runner keeps
/// training, for up to half a year, when no hard run came after it: every one was planned by the
/// coach, or had a clearly lower heart rate. What counted on the day the coach took over also
/// goes on counting until the runner runs hard again.
struct SpeedEvidence {
    struct Effort {
        var run: RunSummary
        var vdot: Double
        /// The first later run that was hard enough to show a change.
        var testedAgain: Date?
        /// When the coach took over while this run still counted, and the first hard run after that.
        var takeover: Date?
        var testedAfterTakeover: Date?

        func isUntested(at date: Date) -> Bool {
            if testedAgain.map({ $0 > date }) ?? true { return true }
            guard let takeover, takeover <= date else { return false }
            return testedAfterTakeover.map { $0 > date } ?? true
        }
    }

    struct Level {
        var vdot: Double
        var run: RunSummary
        /// Older than 8 weeks, and not tested since.
        var isHeld: Bool
    }

    static let window = 56 * 86_400.0
    static let longestHold = 182 * 86_400.0

    let efforts: [Effort]
    private let runDates: [Date]

    init(runs: [RunSummary], analyses: [UUID: RunAnalysis] = [:], knowledge: CoachKnowledge = .none) {
        let sorted = runs.sorted { $0.startDate < $1.startDate }
        runDates = sorted.filter { $0.distanceMeters >= 1000 && $0.duration >= 300 }.map(\.startDate)
        let found = sorted.compactMap { run in ProgressReport.effort(of: run, analysis: analyses[run.id]).map { (run, $0) } }
        let takeovers = knowledge.takeovers
        efforts = found.enumerated().map { index, item in
            let later = found[(index + 1)...]
            let next = later.first { Self.isTest($0.0, against: item.0, knowledge: knowledge) }
            var effort = Effort(run: item.0, vdot: item.1, testedAgain: next?.0.startDate)
            if let start = takeovers.first(where: { $0 > item.0.startDate }), start.timeIntervalSince(item.0.startDate) < Self.window {
                effort.takeover = start
                effort.testedAfterTakeover = later.first {
                    $0.0.startDate > start && Self.isTest($0.0, against: item.0, knowledge: knowledge)
                }?.0.startDate
            }
            return effort
        }
    }

    /// Whether `run` was hard enough to compare its speed with `best`.
    static func isTest(_ run: RunSummary, against best: RunSummary, knowledge: CoachKnowledge) -> Bool {
        if knowledge.wasUnwell(at: run.startDate) { return false }
        // The coach sets the speed of planned sessions. Only the race is all-out.
        if let session = knowledge.session(for: run.id) { return session.kind == .race }
        guard let heart = run.averageHeartRate, let bestHeart = best.averageHeartRate else { return true }
        return heart >= bestHeart - 3
    }

    func level(at date: Date) -> Level? {
        let past = efforts.filter { $0.run.startDate <= date && date.timeIntervalSince($0.run.startDate) < Self.longestHold }
        let training = keptTraining(until: date)
        let valid = past.filter { effort in
            if date.timeIntervalSince(effort.run.startDate) < Self.window { return true }
            return training && effort.isUntested(at: date)
        }
        return valid.max { $0.vdot < $1.vdot }.map {
            Level(vdot: $0.vdot, run: $0.run, isHeld: date.timeIntervalSince($0.run.startDate) >= Self.window)
        }
    }

    /// A run in at least six of the last eight weeks.
    private func keptTraining(until date: Date) -> Bool {
        let weeks = runDates.compactMap { run -> Int? in
            let age = date.timeIntervalSince(run)
            return age >= 0 && age < Self.window ? Int(age / (7 * 86_400)) : nil
        }
        return Set(weeks).count >= 6
    }
}
