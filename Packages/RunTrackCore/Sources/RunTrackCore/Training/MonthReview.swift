import Foundation

/// A month of running in numbers, for the coach's monthly review and the animated recap.
public struct MonthRecap: Codable, Equatable, Sendable, Identifiable {
    /// The first moment of the month.
    public var month: Date
    public var runs: Int
    public var kilometers: Double
    public var seconds: Double
    /// Meters climbed, when the runs had routes with heights.
    public var climbMeters: Double?
    public var activeDays: Int
    /// The most days in a row with a run.
    public var longestStreakDays: Int
    public var longestRunKm: Double
    public var longestRunDate: Date?
    /// Fastest average pace of a run of 3 km or more, seconds per km.
    public var fastestPace: Double?
    public var fastestRunKm: Double?
    public var fastestRunDate: Date?
    public var averageHeartRate: Double?
    /// Kilometers in each week that touches the month, first week first.
    public var weeklyKm: [Double]
    /// Days of the month with a run (1 = the first).
    public var runDays: [Int]
    public var daysInMonth: Int
    /// Monday = 1 … Sunday = 7, the day the runner ran most often.
    public var favoriteWeekday: Int?
    public var previousKilometers: Double
    public var previousRuns: Int
    /// Personal bests and medals won in the month, as short titles ("5K record").
    public var records: [String]
    /// Plan sessions done and planned in the month, when there was a plan.
    public var planDone: Int?
    public var planPlanned: Int?
    /// Runs of the month the plan wanted easy or long.
    public var planEasy: Int?
    /// The distance was about what the plan asked for, over the whole month.
    public var asPlanned: Bool?
    /// What the runner told the coach about the month, such as a cold, as a sentence.
    public var reason: String?
    /// The coach's review, written once the month is over.
    public var coachText: String?

    public var id: Date { month }

    /// "November 2026" in the app's language.
    public var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.current == .german ? "de_DE" : "en_US")
        f.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return f.string(from: month.addingTimeInterval(14 * 86_400)) // mid-month, safe in any time zone
    }

    /// "November".
    public var monthName: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: AppLanguage.current == .german ? "de_DE" : "en_US")
        f.setLocalizedDateFormatFromTemplate("MMMM")
        return f.string(from: month.addingTimeInterval(14 * 86_400)) // mid-month, safe in any time zone
    }

    /// Change in distance against the month before, in percent. Nil without runs before.
    public var changePercent: Int? {
        guard previousKilometers >= 1 else { return nil }
        return Int(((kilometers - previousKilometers) / previousKilometers * 100).rounded())
    }
}

public enum MonthReview {
    /// The start of the month before the one `now` is in.
    public static func lastFullMonth(before now: Date, calendar: Calendar = .current) -> Date {
        let thisMonth = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return calendar.date(byAdding: .month, value: -1, to: thisMonth) ?? thisMonth
    }

    /// The numbers for the month that starts at `month`.
    /// `climb` gives meters climbed per run where known; `records` the titles of records set in the month.
    public static func recap(month: Date, runs: [RunSummary], plan: TrainingPlan?, notes: [CoachNote] = [], records: [String] = [],
                             climb: [UUID: Double] = [:], now: Date = Date(), calendar: Calendar = .current) -> MonthRecap {
        let interval = calendar.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 30 * 86_400)
        let inMonth = runs.filter { interval.contains($0.startDate) }.sorted { $0.startDate < $1.startDate }
        let before = calendar.date(byAdding: .month, value: -1, to: interval.start).flatMap { calendar.dateInterval(of: .month, for: $0) }
        let previous = before.map { b in runs.filter { b.contains($0.startDate) } } ?? []
        let daysInMonth = calendar.range(of: .day, in: .month, for: interval.start)?.count ?? 30

        let days = Set(inMonth.map { calendar.component(.day, from: $0.startDate) }).sorted()
        var streak = 0, best = 0, last = -10
        for day in days {
            streak = day == last + 1 ? streak + 1 : 1
            best = max(best, streak)
            last = day
        }

        let longest = inMonth.max { $0.distanceMeters < $1.distanceMeters }
        let fastest = inMonth.filter { $0.distanceMeters >= 3000 && $0.pace != nil }
            .min { ($0.pace?.secondsPerKilometer ?? .infinity) < ($1.pace?.secondsPerKilometer ?? .infinity) }
        let withHR = inMonth.compactMap(\.averageHeartRate)
        let climbs = inMonth.compactMap { climb[$0.id] }

        var weekly: [Double] = []
        var weekStart = calendar.dateInterval(of: .weekOfYear, for: interval.start)?.start ?? interval.start
        while weekStart < interval.end {
            let end = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) ?? interval.end
            let km = inMonth.filter { $0.startDate >= weekStart && $0.startDate < end }.reduce(0) { $0 + $1.distanceMeters } / 1000
            weekly.append((km * 10).rounded() / 10)
            weekStart = end
        }

        var weekdays: [Int: Int] = [:]
        for run in inMonth {
            let weekday = (calendar.component(.weekday, from: run.startDate) + 5) % 7 + 1 // Monday = 1
            weekdays[weekday, default: 0] += 1
        }
        let favorite = weekdays.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
            .flatMap { $0.value >= 2 ? $0.key : nil }

        var planDone: Int?, planPlanned: Int?, planEasy: Int?, asPlanned: Bool?
        if let plan {
            let planned = plan.allSessions.filter { interval.contains($0.date) && $0.date < now }
            if !planned.isEmpty {
                let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
                planPlanned = planned.count
                planDone = planned.filter { statuses[$0.id]?.run != nil }.count
            }
            // Earlier plans count here too.
            let end = min(now, interval.end)
            let knowledge = CoachKnowledge(plan: plan, runs: runs.filter { $0.startDate < end }, now: end, calendar: calendar)
            let easy = knowledge.plannedRuns(from: interval.start, to: end).easy
            if easy > 0 { planEasy = easy }
            if knowledge.covers(since: interval.start.addingTimeInterval(3 * 86_400)) {
                asPlanned = knowledge.isAsPlanned(meters: inMonth.reduce(0) { $0 + $1.distanceMeters }, lastDays: end.timeIntervalSince(interval.start) / 86_400)
            }
        }

        return MonthRecap(
            month: interval.start,
            runs: inMonth.count,
            kilometers: (inMonth.reduce(0) { $0 + $1.distanceMeters } / 100).rounded() / 10,
            seconds: inMonth.reduce(0) { $0 + $1.duration },
            climbMeters: climbs.isEmpty ? nil : climbs.reduce(0, +).rounded(),
            activeDays: days.count,
            longestStreakDays: best,
            longestRunKm: ((longest?.distanceMeters ?? 0) / 100).rounded() / 10,
            longestRunDate: longest?.startDate,
            fastestPace: fastest?.pace?.secondsPerKilometer,
            fastestRunKm: fastest.map { ($0.distanceMeters / 100).rounded() / 10 },
            fastestRunDate: fastest?.startDate,
            averageHeartRate: withHR.isEmpty ? nil : (withHR.reduce(0, +) / Double(withHR.count)).rounded(),
            weeklyKm: weekly,
            runDays: days,
            daysInMonth: daysInMonth,
            favoriteWeekday: favorite,
            previousKilometers: (previous.reduce(0) { $0 + $1.distanceMeters } / 100).rounded() / 10,
            previousRuns: previous.count,
            records: records,
            planDone: planDone,
            planPlanned: planPlanned,
            planEasy: planEasy,
            asPlanned: asPlanned,
            reason: CoachKnowledge(weeks: [], notes: notes, runs: [], now: now, calendar: calendar)
                .reason(from: interval.start, to: interval.end.addingTimeInterval(-1))
        )
    }

    /// What the coach is asked at the start of a month.
    public static func coachRequest(for recap: MonthRecap) -> String {
        var lines = ["Write my monthly review for \(englishTitle(recap.month)). The numbers:"]
        lines.append("- \(recap.runs) runs, \(String(format: "%.1f", recap.kilometers)) km, \(RunFormat.duration(recap.seconds)) running, on \(recap.activeDays) of \(recap.daysInMonth) days; longest streak \(recap.longestStreakDays) days")
        lines.append("- Month before: \(recap.previousRuns) runs, \(String(format: "%.1f", recap.previousKilometers)) km")
        lines.append("- Weekly km: " + recap.weeklyKm.map { String(format: "%.1f", $0) }.joined(separator: ", "))
        lines.append("- Longest run \(String(format: "%.1f", recap.longestRunKm)) km")
        if let pace = recap.fastestPace, let km = recap.fastestRunKm {
            lines.append("- Fastest run: \(Pace(secondsPerKilometer: pace).formatted) /km over \(String(format: "%.1f", km)) km")
        }
        if let hr = recap.averageHeartRate { lines.append("- Average heart rate \(Int(hr))") }
        if let climb = recap.climbMeters { lines.append("- Climbed \(Int(climb)) m") }
        if !recap.records.isEmpty { lines.append("- Records and medals: " + recap.records.joined(separator: "; ")) }
        if let done = recap.planDone, let planned = recap.planPlanned { lines.append("- Plan sessions done: \(done) of \(planned)") }
        if let easy = recap.planEasy { lines.append("- The plan asked for \(easy) of these runs to be easy or long, so their slower pace was intended") }
        if recap.asPlanned == true { lines.append("- The month's distance is about what the plan asked for, also where it is less or more than the month before") }
        if let reason = recap.reason { lines.append("- From your notes on this month: \(reason)") }
        lines.append("""
        In about 150 words, in plain friendly sentences: what went well, what to watch (load jumps, consistency, easy runs too fast), \
        and one or two concrete focuses for this month that fit my plan. No headings or lists.
        """)
        return lines.joined(separator: "\n")
    }

    /// A short review without the language model.
    public static func offlineText(for recap: MonthRecap) -> String {
        var parts: [String] = []
        parts.append(L10n.tr("%@: %@ runs and %@ km on %@ days.", recap.monthName, "\(recap.runs)",
                             String(format: "%.1f", locale: Locale.current, recap.kilometers), "\(recap.activeDays)"))
        if let change = recap.changePercent {
            if change < 0, recap.asPlanned == true {
                parts.append(L10n.tr("%@%% less than the month before, as your plan asked.", "\(-change)"))
            } else if change < 0, let reason = recap.reason {
                parts.append(L10n.tr("%@%% less than the month before.", "\(-change)") + " " + reason)
            } else if change >= 25 {
                parts.append(L10n.tr("That is %@%% more than the month before. A big jump: keep easy runs truly easy so your body keeps up.", "\(change)"))
            } else if change >= 0 {
                parts.append(L10n.tr("Up %@%% on the month before: steady growth.", "\(change)"))
            } else {
                parts.append(L10n.tr("%@%% less than the month before. If that was planned rest, good; otherwise build back gently.", "\(-change)"))
            }
        }
        if !recap.records.isEmpty {
            parts.append(L10n.tr("New bests: %@.", recap.records.prefix(3).joined(separator: ", ")))
        }
        if let done = recap.planDone, let planned = recap.planPlanned {
            parts.append(L10n.tr("You ran %@ of %@ planned sessions.", "\(done)", "\(planned)"))
        }
        return parts.joined(separator: " ")
    }

    static func englishTitle(_ month: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMMM yyyy"
        return f.string(from: month.addingTimeInterval(14 * 86_400)) // mid-month, safe in any time zone
    }
}
