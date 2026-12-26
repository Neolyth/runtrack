import Foundation

/// The runner's best efforts, for the records list.
public struct PersonalRecords: Equatable, Sendable {
    public var longestRun: RunSummary?
    /// Best average pace over a run of at least 5 km.
    public var fastestRun: RunSummary?
    public var longestDuration: RunSummary?
    /// The calendar week with the most distance.
    public var biggestWeek: WeekTotal?

    public var isEmpty: Bool { longestRun == nil && fastestRun == nil && longestDuration == nil && biggestWeek == nil }
}

extension RunStats {
    /// Kilometers run on each day of the week containing `now`, first weekday first.
    public static func dailyDistances(for runs: [RunSummary], weekOf now: Date, calendar: Calendar = .current) -> [Double] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return Array(repeating: 0, count: 7) }
        var days = Array(repeating: 0.0, count: 7)
        for run in runs where week.contains(run.startDate) {
            let start = calendar.startOfDay(for: run.startDate)
            let index = calendar.dateComponents([.day], from: week.start, to: start).day ?? 0
            if days.indices.contains(index) { days[index] += run.distanceMeters }
        }
        return days
    }

    /// How many weeks in a row have at least one run, counting back from the week of `now`.
    /// A current week without a run yet does not break the streak: it just is not counted.
    public static func weekStreak(for runs: [RunSummary], endingAt now: Date, calendar: Calendar = .current) -> Int {
        guard let currentWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        var activeWeeks = Set<Date>()
        for run in runs {
            if let start = calendar.dateInterval(of: .weekOfYear, for: run.startDate)?.start { activeWeeks.insert(start) }
        }
        var streak = 0
        var week = currentWeek
        if !activeWeeks.contains(week) {
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { return 0 }
            week = previous
        }
        while activeWeeks.contains(week) {
            streak += 1
            guard let previous = calendar.date(byAdding: .weekOfYear, value: -1, to: week) else { break }
            week = previous
        }
        return streak
    }

    public static func records(for runs: [RunSummary], calendar: Calendar = .current) -> PersonalRecords {
        var records = PersonalRecords()
        let real = runs.filter { $0.distanceMeters >= 500 && $0.duration > 0 }
        records.longestRun = real.max { $0.distanceMeters < $1.distanceMeters }
        records.longestDuration = real.max { $0.duration < $1.duration }
        records.fastestRun = real.filter { $0.distanceMeters >= 5000 }
            .min { ($0.pace?.secondsPerKilometer ?? .infinity) < ($1.pace?.secondsPerKilometer ?? .infinity) }

        var weeks: [Date: WeekTotal] = [:]
        for run in real {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: run.startDate)?.start else { continue }
            var total = weeks[start] ?? WeekTotal(weekStart: start, distanceMeters: 0, duration: 0, runCount: 0)
            total.distanceMeters += run.distanceMeters
            total.duration += run.duration
            total.runCount += 1
            weeks[start] = total
        }
        records.biggestWeek = weeks.values.max { ($0.distanceMeters, $1.weekStart) < ($1.distanceMeters, $0.weekStart) }
        return records
    }

    /// Climb in meters over a recorded track.
    public static func elevationGain(for points: [TrackPoint]) -> Double {
        guard let first = points.first else { return 0 }
        var tracker = RunTracker()
        // Recorded tracks were already filtered once; do not drop more of them here.
        tracker.maxHorizontalAccuracy = .infinity
        tracker.start(at: first.timestamp)
        for point in points { tracker.add(point) }
        return tracker.elevationGainMeters
    }
}

extension RunFormat {
    /// "Morning Run", "Evening Run" and so on, from the time the run started.
    public static func title(for date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<11: return L10n.tr("Morning Run")
        case 11..<14: return L10n.tr("Lunch Run")
        case 14..<18: return L10n.tr("Afternoon Run")
        case 18..<22: return L10n.tr("Evening Run")
        default: return L10n.tr("Night Run")
        }
    }

    /// "Good morning" style greeting for the home screen.
    public static func greeting(at date: Date, calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: return L10n.tr("Good morning")
        case 12..<18: return L10n.tr("Good afternoon")
        default: return L10n.tr("Good evening")
        }
    }

    /// "1 h 05 min" or "42 min", for totals where seconds are noise.
    public static func hoursMinutes(_ seconds: Double) -> String {
        let minutes = max(0, Int((seconds / 60).rounded()))
        return minutes >= 60 ? String(format: "%d h %02d min", minutes / 60, minutes % 60) : "\(minutes) min"
    }

    /// One decimal, for compact places: "12.4".
    public static func kilometersShort(_ meters: Double) -> String {
        String(format: "%.1f", locale: Locale.current, max(0, meters) / 1000)
    }

    /// A planned distance or goal, with a decimal only when it has one: "20" or "16.5".
    public static func goalKilometers(_ km: Double) -> String {
        let tenths = (max(0, km) * 10).rounded() / 10
        return String(format: tenths == tenths.rounded() ? "%.0f" : "%.1f", locale: Locale.current, tenths)
    }
}
