import Foundation

public enum PlanPhase: String, Codable, Sendable {
    case base, build, peak, taper, race

    public var name: String {
        switch self {
        case .base: return L10n.tr("Base")
        case .build: return L10n.tr("Build")
        case .peak: return L10n.tr("Peak")
        case .taper: return L10n.tr("Taper")
        case .race: return L10n.tr("Race week")
        }
    }

    public var purpose: String {
        switch self {
        case .base: return L10n.tr("Easy distance and the habit of running often.")
        case .build: return L10n.tr("More distance, and faster sessions to raise your pace.")
        case .peak: return L10n.tr("The hardest weeks: race-specific sessions and the longest runs.")
        case .taper: return L10n.tr("Less distance so you arrive fresh, keeping a little speed.")
        case .race: return L10n.tr("Short and sharp, then race day.")
        }
    }
}

public enum SessionKind: String, Codable, Sendable {
    case easy, strides, long, tempo, threshold, intervals, racePace, progression, shakeout, race

    public var isQuality: Bool {
        switch self {
        case .tempo, .threshold, .intervals, .racePace, .progression: return true
        default: return false
        }
    }

    /// SF Symbol for the session.
    public var symbol: String {
        switch self {
        case .easy, .shakeout: return "figure.run"
        case .strides: return "hare"
        case .long: return "road.lanes"
        case .tempo, .threshold: return "speedometer"
        case .intervals: return "repeat"
        case .racePace, .progression: return "gauge.with.dots.needle.67percent"
        case .race: return "flag.checkered"
        }
    }
}

/// One part of a structured session, such as "800 m at 4:05–4:15".
public struct WorkoutStep: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case warmup, run, recover, cooldown }

    public var id: Int
    public var kind: Kind
    public var label: String
    /// The step ends after this distance in meters, or
    public var meters: Double?
    /// after this many seconds.
    public var seconds: Double?
    public var pace: PaceRange?

    public init(id: Int, kind: Kind, label: String, meters: Double? = nil, seconds: Double? = nil, pace: PaceRange? = nil) {
        self.id = id
        self.kind = kind
        self.label = label
        self.meters = meters
        self.seconds = seconds
        self.pace = pace
    }

    /// "800 m", "2 km" or "1:30".
    public var lengthText: String {
        if let meters {
            return meters >= 1000 ? String(format: meters.truncatingRemainder(dividingBy: 1000) == 0 ? "%.0f km" : "%.1f km", locale: Locale.current, meters / 1000) : "\(Int(meters)) m"
        }
        if let seconds { return seconds >= 60 && seconds.truncatingRemainder(dividingBy: 60) == 0 ? L10n.tr("%@ min", "\(Int(seconds / 60))") : RunFormat.duration(seconds) }
        return ""
    }
}

/// A run in the plan.
public struct PlannedSession: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var kind: SessionKind
    public var title: String
    /// One line: "8 km easy at 5:50–6:25 /km".
    public var summary: String
    /// Why this session is in the plan.
    public var purpose: String
    public var distanceKm: Double
    public var steps: [WorkoutStep]
    /// A saved route to run this session on. Optional, so plans saved before still load.
    public var routeID: UUID?
    /// The runner or the coach changed the steps. The weekly rebuild keeps such a session as it is.
    public var isCustom: Bool?
    /// The day the plan first put this session on, when the runner moved it. The weekly
    /// rebuild uses it to put the rebuilt session on the runner's day again.
    public var movedFrom: Date?

    public init(id: UUID = UUID(), date: Date, kind: SessionKind, title: String, summary: String, purpose: String, distanceKm: Double, steps: [WorkoutStep],
                routeID: UUID? = nil, isCustom: Bool? = nil) {
        self.routeID = routeID
        self.isCustom = isCustom
        self.id = id
        self.date = date
        self.kind = kind
        self.title = title
        self.summary = summary
        self.purpose = purpose
        self.distanceKm = distanceKm
        self.steps = steps
    }
}

public struct PlanWeek: Codable, Equatable, Sendable, Identifiable {
    /// 1 for the first week of the plan.
    public var number: Int
    public var startDate: Date
    public var phase: PlanPhase
    public var isRecoveryWeek: Bool
    public var sessions: [PlannedSession]

    public var id: Int { number }
    public var plannedKm: Double { sessions.reduce(0) { $0 + $1.distanceKm } }
}

/// The coach's follow-up after a run.
public struct RunFeedback: Codable, Equatable, Sendable {
    public var runID: UUID
    public var date: Date
    public var text: String

    public init(runID: UUID, date: Date, text: String) {
        self.runID = runID
        self.date = date
        self.text = text
    }
}

/// A note about a change the plan made to itself.
public struct PlanAdjustment: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var date: Date
    public var text: String

    public init(id: UUID = UUID(), date: Date, text: String) {
        self.id = id
        self.date = date
        self.text = text
    }
}

public struct TrainingPlan: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var goal: TrainingGoal
    public var createdAt: Date
    public var assessment: FitnessAssessment
    public var paces: TrainingPaces
    public var weeks: [PlanWeek]
    public var adjustments: [PlanAdjustment]
    /// Start of the last week the plan adapted itself for.
    public var lastAdaptedWeek: Date?
    /// The coach's words about the plan, written by the language model when it is set up.
    public var coachNote: String?
    /// What the coach found in the data before the plan was built.
    public var calibration: PlanCalibration?
    /// Runs the plan has already reacted to. Optional so older saved plans still load.
    public var reviewedRunIDs: [UUID]?
    /// The coach's words on the latest run.
    public var lastRunFeedback: RunFeedback?
    /// Days the runner skipped a session on. The weekly rebuild leaves them free.
    public var skippedDays: [Date]?
    /// What earlier plans asked for, so the coach still knows it after a new plan was made.
    public var pastWeeks: [PlanWeek]?

    public var allSessions: [PlannedSession] { weeks.flatMap(\.sessions) }

    public func week(containing date: Date, calendar: Calendar = .current) -> PlanWeek? {
        guard let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start else { return nil }
        return weeks.first { calendar.isDate($0.startDate, inSameDayAs: start) }
    }

    public func sessions(on date: Date, calendar: Calendar = .current) -> [PlannedSession] {
        allSessions.filter { calendar.isDate($0.date, inSameDayAs: date) }
    }

    /// The next session on or after the start of `date`'s day.
    public func nextSession(from date: Date, calendar: Calendar = .current) -> PlannedSession? {
        let day = calendar.startOfDay(for: date)
        return allSessions.first { $0.date >= day }
    }

    public var raceSession: PlannedSession? { allSessions.last { $0.kind == .race } }
}
