import Foundation

/// The race a training plan works toward.
public enum RaceDistance: String, Codable, CaseIterable, Sendable, Identifiable {
    case fiveK, tenK, half, marathon

    public var id: String { rawValue }

    public var meters: Double {
        switch self {
        case .fiveK: return 5000
        case .tenK: return 10000
        case .half: return 21097.5
        case .marathon: return 42195
        }
    }

    /// For tight places such as a segmented picker.
    public var shortName: String {
        switch self {
        case .half: return L10n.tr("Half")
        case .fiveK: return AppLanguage.current == .german ? "5 km" : "5K"
        case .tenK: return AppLanguage.current == .german ? "10 km" : "10K"
        default: return name
        }
    }

    public var name: String {
        switch self {
        case .fiveK: return L10n.tr("5K")
        case .tenK: return L10n.tr("10K")
        case .half: return L10n.tr("Half marathon")
        case .marathon: return L10n.tr("Marathon")
        }
    }

    /// Fewer weeks than this and the plan is more of a sharpening block than a build.
    public var recommendedWeeks: Int {
        switch self {
        case .fiveK: return 8
        case .tenK: return 10
        case .half: return 12
        case .marathon: return 16
        }
    }

    /// Weekly distance a runner should comfortably handle before the plan starts, in km.
    var baseWeeklyKm: Double {
        switch self {
        case .fiveK: return 12
        case .tenK: return 18
        case .half: return 25
        case .marathon: return 35
        }
    }

    /// Peak weekly distance for someone running five times a week, in km.
    var peakWeeklyKm: Double {
        switch self {
        case .fiveK: return 32
        case .tenK: return 42
        case .half: return 52
        case .marathon: return 70
        }
    }

    /// The longest run of the plan, in km.
    var peakLongRunKm: Double {
        switch self {
        case .fiveK: return 10
        case .tenK: return 14
        case .half: return 19
        case .marathon: return 32
        }
    }

    /// Easier weeks before race week.
    var taperWeeks: Int {
        switch self {
        case .fiveK, .tenK: return 0
        case .half: return 1
        case .marathon: return 2
        }
    }
}

/// What the runner wants to achieve.
public struct TrainingGoal: Codable, Equatable, Sendable {
    public var distance: RaceDistance
    public var raceDate: Date
    /// Finish time the runner hopes for, in seconds. Nil means "just finish strong".
    public var targetTime: Double?
    /// Runs per week, 3 to 6.
    public var runsPerWeek: Int
    /// Day of the long run, as a Calendar weekday (1 is Sunday, 7 is Saturday).
    public var longRunWeekday: Int
    /// The race's name, such as "Vienna City Half".
    public var raceName: String
    /// A recent race or time trial, which says more about fitness than training runs.
    public var recentRaceMeters: Double?
    public var recentRaceSeconds: Double?

    public init(distance: RaceDistance, raceDate: Date, targetTime: Double? = nil, runsPerWeek: Int = 4, longRunWeekday: Int = 1, raceName: String = "",
                recentRaceMeters: Double? = nil, recentRaceSeconds: Double? = nil) {
        self.recentRaceMeters = recentRaceMeters
        self.recentRaceSeconds = recentRaceSeconds
        self.distance = distance
        self.raceDate = raceDate
        self.targetTime = targetTime
        self.runsPerWeek = min(6, max(3, runsPerWeek))
        self.longRunWeekday = min(7, max(1, longRunWeekday))
        self.raceName = raceName
    }

    /// "Vienna City Half" or "Half marathon".
    public var title: String {
        raceName.trimmingCharacters(in: .whitespaces).isEmpty ? distance.name : raceName
    }
}
