import Foundation

/// What a runner shares about themselves with the people who follow them.
public struct FriendProfile: Codable, Equatable, Identifiable, Sendable {
    /// The runner's friend code; also the id.
    public var code: String
    public var name: String
    /// Kilometers per week for the last `SocialStats.weeks` weeks, oldest first,
    /// ending with the week that starts at `weekStart`.
    public var weeklyKilometers: [Double]
    public var weekStart: Date
    public var streakWeeks: Int
    /// For example "Half marathon on 12 Apr", when they follow a training plan.
    public var goal: String?
    public var updatedAt: Date

    public var id: String { code }

    public init(code: String, name: String, weeklyKilometers: [Double], weekStart: Date, streakWeeks: Int, goal: String? = nil, updatedAt: Date) {
        self.code = code
        self.name = name
        self.weeklyKilometers = weeklyKilometers
        self.weekStart = weekStart
        self.streakWeeks = streakWeeks
        self.goal = goal
        self.updatedAt = updatedAt
    }

    /// The first letter of the name, for the round picture.
    public var initial: String {
        name.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }

    /// Weekly kilometers lined up with the weeks ending at `now`, oldest first. A profile
    /// that was last updated some weeks ago is moved along, with zeros for weeks it does
    /// not know about yet.
    public func weeks(endingAt now: Date, count: Int = SocialStats.weeks, calendar: Calendar = .current) -> [WeekTotal] {
        guard count > 0, let currentWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        let profileWeek = calendar.dateInterval(of: .weekOfYear, for: weekStart)?.start ?? weekStart
        let shift = calendar.dateComponents([.weekOfYear], from: profileWeek, to: currentWeek).weekOfYear ?? 0
        return (0..<count).compactMap { i in
            let weeksAgo = count - 1 - i
            guard let start = calendar.date(byAdding: .weekOfYear, value: -weeksAgo, to: currentWeek) else { return nil }
            let indexFromEnd = weeksAgo - shift
            let index = weeklyKilometers.count - 1 - indexFromEnd
            let km = indexFromEnd >= 0 && weeklyKilometers.indices.contains(index) ? weeklyKilometers[index] : 0
            return WeekTotal(weekStart: start, distanceMeters: km * 1000, duration: 0, runCount: 0)
        }
    }
}

/// One run as the people who follow its runner see it.
public struct SharedRun: Codable, Equatable, Identifiable, Sendable {
    /// Stable for the same run, so sharing it again updates it instead of adding a copy.
    public var id: String
    public var ownerCode: String
    public var startDate: Date
    /// Moving time in seconds.
    public var duration: Double
    public var distanceMeters: Double
    public var averageHeartRate: Double?
    /// Simplified track, empty when the runner does not share maps or the run has no GPS.
    public var track: [GeoPoint]

    public init(id: String, ownerCode: String, startDate: Date, duration: Double, distanceMeters: Double, averageHeartRate: Double? = nil, track: [GeoPoint] = []) {
        self.id = id
        self.ownerCode = ownerCode
        self.startDate = startDate
        self.duration = duration
        self.distanceMeters = distanceMeters
        self.averageHeartRate = averageHeartRate
        self.track = track
    }

    public var pace: Pace? { Pace(meters: distanceMeters, seconds: duration) }

    public static func id(for runID: UUID) -> String { "run-\(runID.uuidString.lowercased())" }

    /// A run from Apple Health, ready to share. The track is simplified to a few hundred
    /// points and, if asked, cut short at both ends.
    public static func from(_ run: RunSummary, ownerCode: String, track: [GeoPoint], trimEndsMeters: Double = 0) -> SharedRun {
        let points = Polyline.simplify(trimEndsMeters > 0 ? Polyline.trimEnds(track, meters: trimEndsMeters) : track)
        return SharedRun(
            id: id(for: run.id), ownerCode: ownerCode, startDate: run.startDate, duration: run.duration,
            distanceMeters: run.distanceMeters, averageHeartRate: run.averageHeartRate, track: points
        )
    }
}

/// A line of the weekly ranking among the runner and the people they follow.
public struct WeekStanding: Equatable, Identifiable, Sendable {
    public var code: String
    public var name: String
    public var distanceMeters: Double
    public var runCount: Int
    public var isMe: Bool
    public var id: String { code }
}

public enum SocialStats {
    /// How many weeks of history a profile carries.
    public static let weeks = 12
    /// How far back runs are shared and shown in the feed.
    public static let feedDays = 30

    /// The profile to share, from the runner's own runs.
    public static func profile(code: String, name: String, runs: [RunSummary], goal: String?, now: Date, calendar: Calendar = .current) -> FriendProfile {
        let totals = RunStats.weeklyTotals(for: runs, weeks: weeks, endingAt: now, calendar: calendar)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        return FriendProfile(
            code: code, name: name,
            weeklyKilometers: totals.map { ($0.distanceMeters / 100).rounded() / 10 },
            weekStart: weekStart,
            streakWeeks: RunStats.weekStreak(for: runs, endingAt: now, calendar: calendar),
            goal: goal, updatedAt: now
        )
    }

    /// The runner's own runs that should be shared: those of the last `feedDays` days
    /// that are long enough to count, newest first.
    public static func runsToShare(_ runs: [RunSummary], now: Date) -> [RunSummary] {
        let since = now.addingTimeInterval(-Double(feedDays) * 86_400)
        return runs.filter { $0.startDate >= since && $0.distanceMeters >= 200 }.sorted { $0.startDate > $1.startDate }
    }

    /// This week's distance for the runner and everyone they follow, most first.
    /// Friends' distances come from the runs they shared.
    public static func standings(me: (code: String, name: String), myRuns: [RunSummary], friends: [FriendProfile], friendRuns: [SharedRun], now: Date, calendar: Calendar = .current) -> [WeekStanding] {
        guard let week = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        let mine = myRuns.filter { week.contains($0.startDate) }
        var rows = [WeekStanding(code: me.code, name: me.name, distanceMeters: mine.reduce(0) { $0 + $1.distanceMeters }, runCount: mine.count, isMe: true)]
        for friend in friends where friend.code != me.code {
            let runs = friendRuns.filter { $0.ownerCode == friend.code && week.contains($0.startDate) }
            rows.append(WeekStanding(code: friend.code, name: friend.name, distanceMeters: runs.reduce(0) { $0 + $1.distanceMeters }, runCount: runs.count, isMe: false))
        }
        return rows.sorted { ($0.distanceMeters, $0.isMe ? 1 : 0) > ($1.distanceMeters, $1.isMe ? 1 : 0) }
    }
}
