import XCTest
@testable import RunTrackCore

final class InsightsTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func run(_ date: Date, km: Double, minutes: Double = 30) -> RunSummary {
        RunSummary(id: UUID(), startDate: date, duration: minutes * 60, distanceMeters: km * 1000)
    }

    func testDailyDistancesForCurrentWeek() {
        // Wednesday 9 Dec 2026. Week is Mon 7 to Sun 13.
        let runs = [
            run(date(2026, 12, 7), km: 5),
            run(date(2026, 12, 9, hour: 7), km: 3),
            run(date(2026, 12, 9, hour: 19), km: 4),
            run(date(2026, 12, 6), km: 10), // last week
        ]
        let days = RunStats.dailyDistances(for: runs, weekOf: date(2026, 12, 9), calendar: calendar)
        XCTAssertEqual(days, [5000, 0, 7000, 0, 0, 0, 0])
    }

    func testStreakCountsConsecutiveWeeks() {
        let now = date(2026, 12, 9)
        let runs = [
            run(date(2026, 12, 8), km: 5),
            run(date(2026, 12, 1), km: 5),
            run(date(2026, 11, 25), km: 5),
            // gap: no run in the week of 16 Nov
            run(date(2026, 11, 10), km: 5),
        ]
        XCTAssertEqual(RunStats.weekStreak(for: runs, endingAt: now, calendar: calendar), 3)
    }

    func testStreakSurvivesAnEmptyCurrentWeek() {
        let now = date(2026, 12, 7, hour: 8) // Monday morning, nothing yet this week
        let runs = [run(date(2026, 12, 5), km: 5), run(date(2026, 11, 28), km: 5)]
        XCTAssertEqual(RunStats.weekStreak(for: runs, endingAt: now, calendar: calendar), 2)
        XCTAssertEqual(RunStats.weekStreak(for: [], endingAt: now, calendar: calendar), 0)
        XCTAssertEqual(RunStats.weekStreak(for: [run(date(2026, 11, 1), km: 5)], endingAt: now, calendar: calendar), 0)
    }

    func testRecords() {
        let long = run(date(2026, 11, 1), km: 21.1, minutes: 125)
        let fast = run(date(2026, 11, 10), km: 5, minutes: 22)
        let sprint = run(date(2026, 11, 12), km: 1, minutes: 3.5) // too short to count as fastest
        let easy = run(date(2026, 11, 14), km: 8, minutes: 50)
        let records = RunStats.records(for: [long, fast, sprint, easy], calendar: calendar)
        XCTAssertEqual(records.longestRun, long)
        XCTAssertEqual(records.longestDuration, long)
        XCTAssertEqual(records.fastestRun, fast)
        // Week of 9 Nov: 5 + 1 + 8 = 14 km. Week of 26 Oct (1 Nov is a Sunday): 21.1 km.
        XCTAssertEqual(records.biggestWeek?.distanceMeters ?? 0, 21_100, accuracy: 0.001)
        XCTAssertTrue(RunStats.records(for: []).isEmpty)
    }

    func testElevationGain() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let altitudes: [Double] = [100, 104, 108, 105, 112]
        let points = altitudes.enumerated().map { i, altitude in
            TrackPoint(timestamp: t0.addingTimeInterval(Double(i) * 10), latitude: 50 + Double(i) * 0.0002, longitude: 8, altitude: altitude, horizontalAccuracy: 40)
        }
        // +4, +4, down 3, +7 from 105.
        XCTAssertEqual(RunStats.elevationGain(for: points), 15, accuracy: 0.01)
    }

    func testTitlesAndTotals() {
        XCTAssertEqual(RunFormat.title(for: date(2026, 12, 9, hour: 7), calendar: calendar), "Morning Run")
        XCTAssertEqual(RunFormat.title(for: date(2026, 12, 9, hour: 19), calendar: calendar), "Evening Run")
        XCTAssertEqual(RunFormat.title(for: date(2026, 12, 9, hour: 23), calendar: calendar), "Night Run")
        XCTAssertEqual(RunFormat.greeting(at: date(2026, 12, 9, hour: 9), calendar: calendar), "Good morning")
        XCTAssertEqual(RunFormat.greeting(at: date(2026, 12, 9, hour: 21), calendar: calendar), "Good evening")
        XCTAssertEqual(RunFormat.hoursMinutes(3900), "1 h 05 min")
        XCTAssertEqual(RunFormat.hoursMinutes(2520), "42 min")
        XCTAssertEqual(RunFormat.kilometersShort(12_440), "12.4")
    }
}
