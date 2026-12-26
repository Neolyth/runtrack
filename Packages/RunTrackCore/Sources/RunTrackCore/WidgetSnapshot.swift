import Foundation

/// What the home screen widget knows. The app writes it whenever runs, the plan or the weekly
/// goal change; the widget works out what to show on a given day by itself, so it also turns
/// over at midnight and at the start of a week while the app stays closed.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public struct Run: Codable, Equatable, Sendable {
        public var start: Date
        public var seconds: Double
        public var meters: Double

        public init(start: Date, seconds: Double, meters: Double) {
            self.start = start
            self.seconds = seconds
            self.meters = meters
        }

        public var pace: Pace? { Pace(meters: meters, seconds: seconds) }
    }

    public struct Session: Codable, Equatable, Sendable {
        public var date: Date
        public var kind: SessionKind
        public var title: String
        public var distanceKm: Double
    }

    public struct WeekGoal: Codable, Equatable, Sendable {
        public var weekStart: Date
        public var km: Double
        /// Every planned session is done. Optional, so a snapshot saved by an older version still loads.
        public var isComplete: Bool?
    }

    /// The runs of the current week, newest first.
    public var weekRuns: [Run]
    public var lastRun: Run?
    /// Weeks in a row with a run, counted up to the week that starts at `streakWeek`.
    public var streak: Int
    public var streakWeek: Date?
    /// Planned sessions from today on that are not done yet, soonest first.
    public var sessions: [Session]
    /// Planned kilometers of this week and the next ones. Weeks without an entry use `goalKm`.
    public var weekGoals: [WeekGoal]
    public var goalKm: Double
    public var raceTitle: String?
    public var raceDate: Date?

    /// The same goal as on the app's Home screen: the plan's kilometers, or the runner's own goal.
    public init(runs: [RunSummary], plan: TrainingPlan?, weeklyGoalKm: Double, now: Date, calendar: Calendar = .current) {
        let sorted = runs.sorted { $0.startDate > $1.startDate }
        let entries = sorted.map { Run(start: $0.startDate, seconds: $0.duration, meters: $0.distanceMeters) }
        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        let thisWeek = entries.filter { week?.contains($0.start) ?? false }
        weekRuns = thisWeek
        lastRun = entries.first
        let weeksInARow = RunStats.weekStreak(for: runs, endingAt: now, calendar: calendar)
        streak = weeksInARow
        streakWeek = weeksInARow > 0 ? week.flatMap { week in
            thisWeek.isEmpty ? calendar.date(byAdding: .weekOfYear, value: -1, to: week.start) : week.start
        } : nil
        goalKm = weeklyGoalKm

        let today = calendar.startOfDay(for: now)
        let horizon = calendar.date(byAdding: .day, value: 21, to: today) ?? now
        let statuses = plan?.statuses(runs: runs, now: now, calendar: calendar) ?? [:]
        sessions = (plan?.allSessions ?? [])
            .filter { $0.date >= today && $0.date < horizon && statuses[$0.id]?.run == nil }
            .sorted { $0.date < $1.date }
            .map { Session(date: $0.date, kind: $0.kind, title: $0.title, distanceKm: $0.distanceKm) }
        weekGoals = (plan?.weeks ?? [])
            .filter { $0.startDate >= (week?.start ?? today) && $0.startDate < horizon }
            .map { WeekGoal(weekStart: $0.startDate, km: $0.plannedKm,
                            isComplete: plan?.isComplete($0, runs: runs, now: now, calendar: calendar)) }
        raceTitle = plan?.goal.title
        raceDate = plan?.goal.raceDate
    }

    /// The snapshot as it reads on a day, today or later.
    public func day(_ now: Date, calendar: Calendar = .current) -> WidgetDay {
        let week = calendar.dateInterval(of: .weekOfYear, for: now)
        let runs = weekRuns.filter { week?.contains($0.start) ?? false }
        var days = Array(repeating: 0.0, count: 7)
        for run in runs {
            let start = week?.start ?? now
            let index = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: run.start)).day ?? 0
            if days.indices.contains(index) { days[index] += run.meters }
        }
        let today = calendar.startOfDay(for: now)
        // The streak lasts until a whole week has passed without a run.
        var isStreakAlive = false
        if let streakWeek, let start = week?.start,
           let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: start) {
            isStreakAlive = streakWeek >= previous
        }
        var daysToRace: Int?
        if let raceDate, raceDate >= today {
            daysToRace = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: raceDate)).day
        }
        let weekGoal = weekGoals.first { calendar.isDate($0.weekStart, inSameDayAs: week?.start ?? now) }
        return WidgetDay(
            meters: runs.reduce(0) { $0 + $1.meters },
            seconds: runs.reduce(0) { $0 + $1.seconds },
            runCount: runs.count,
            goalKm: weekGoal?.km ?? goalKm,
            isPlanDone: weekGoal?.isComplete ?? false,
            dayMeters: days,
            todayIndex: calendar.dateComponents([.day], from: week?.start ?? today, to: today).day ?? 0,
            streak: isStreakAlive ? streak : 0,
            next: sessions.first { $0.date >= today },
            lastRun: lastRun,
            daysToRace: daysToRace,
            raceTitle: raceTitle
        )
    }

    /// The moments the widget has to change by itself: now, and each of the next midnights.
    public static func refreshDates(from now: Date, days: Int = 7, calendar: Calendar = .current) -> [Date] {
        let today = calendar.startOfDay(for: now)
        return [now] + (1...max(1, days)).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys  // So equal snapshots give equal data.
        return try? encoder.encode(self)
    }

    public static func decode(_ data: Data) -> WidgetSnapshot? {
        try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

/// What the widget shows on one day.
public struct WidgetDay: Equatable, Sendable {
    /// Totals of the week so far.
    public var meters: Double
    public var seconds: Double
    public var runCount: Int
    public var goalKm: Double
    /// Every planned run of the week is done, even if the distance is a little below the goal.
    public var isPlanDone = false
    /// Meters per day of the week, first weekday first.
    public var dayMeters: [Double]
    public var todayIndex: Int
    public var streak: Int
    public var next: WidgetSnapshot.Session?
    public var lastRun: WidgetSnapshot.Run?
    public var daysToRace: Int?
    public var raceTitle: String?

    /// Share of the weekly goal, 0 to 1. A finished plan week is full.
    public var progress: Double { isPlanDone ? 1 : goalKm > 0 ? min(1, max(0, meters / (goalKm * 1000))) : 0 }
    public var hasReachedGoal: Bool { isPlanDone || (goalKm > 0 && meters >= goalKm * 1000) }
    public var metersToGo: Double { isPlanDone ? 0 : max(0, goalKm * 1000 - meters) }
}

extension WidgetDay {
    /// For the widget gallery, before the app has any data.
    public static var sample: WidgetDay {
        WidgetDay(meters: 14_600, seconds: 4900, runCount: 2, goalKm: 24, dayMeters: [0, 5200, 0, 9400, 0, 0, 0], todayIndex: 4, streak: 6,
                  next: nil, lastRun: .init(start: Date().addingTimeInterval(-86_400), seconds: 3150, meters: 9400), daysToRace: nil, raceTitle: nil)
    }
}
