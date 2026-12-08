import Foundation

/// A finished run as shown in history and charts.
public struct RunSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let startDate: Date
    /// Moving time in seconds.
    public let duration: Double
    public let distanceMeters: Double
    /// Beats per minute, when a heart rate sensor recorded the run.
    public let averageHeartRate: Double?
    public let activeEnergyKilocalories: Double?
    /// The app or device that recorded the run.
    public let sourceName: String

    public init(id: UUID, startDate: Date, duration: Double, distanceMeters: Double, averageHeartRate: Double? = nil, activeEnergyKilocalories: Double? = nil, sourceName: String = "") {
        self.id = id
        self.startDate = startDate
        self.duration = duration
        self.distanceMeters = distanceMeters
        self.averageHeartRate = averageHeartRate
        self.activeEnergyKilocalories = activeEnergyKilocalories
        self.sourceName = sourceName
    }

    public var pace: Pace? { Pace(meters: distanceMeters, seconds: duration) }
}

/// Totals for one calendar week.
public struct WeekTotal: Identifiable, Equatable, Sendable {
    public let weekStart: Date
    public var distanceMeters: Double
    public var duration: Double
    public var runCount: Int

    public var id: Date { weekStart }
}

public enum RunStats {
    /// Totals for the most recent `weeks` calendar weeks ending with the week of `now`,
    /// oldest first. Weeks without runs are included with zeros so charts keep their shape.
    public static func weeklyTotals(for runs: [RunSummary], weeks: Int, endingAt now: Date, calendar: Calendar = .current) -> [WeekTotal] {
        guard weeks > 0, let currentWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        var totals: [Date: WeekTotal] = [:]
        var order: [Date] = []
        for offset in stride(from: weeks - 1, through: 0, by: -1) {
            guard let start = calendar.date(byAdding: .weekOfYear, value: -offset, to: currentWeek) else { continue }
            totals[start] = WeekTotal(weekStart: start, distanceMeters: 0, duration: 0, runCount: 0)
            order.append(start)
        }
        for run in runs {
            guard let start = calendar.dateInterval(of: .weekOfYear, for: run.startDate)?.start, var total = totals[start] else { continue }
            total.distanceMeters += run.distanceMeters
            total.duration += run.duration
            total.runCount += 1
            totals[start] = total
        }
        return order.compactMap { totals[$0] }
    }
}
