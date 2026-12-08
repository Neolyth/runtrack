import XCTest
@testable import RunTrackCore

final class RunStatsTests: XCTestCase {
    var calendar: Calendar = {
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

    func testGroupsRunsIntoWeeksStartingMonday() {
        // Tuesday 8 Dec 2026. The week starts Monday 7 Dec.
        let now = date(2026, 12, 8)
        let runs = [
            run(date(2026, 12, 7), km: 5),
            run(date(2026, 12, 8), km: 8),
            run(date(2026, 12, 6), km: 10),   // Sunday, previous week
            run(date(2026, 11, 1), km: 21),   // outside the window
        ]
        let totals = RunStats.weeklyTotals(for: runs, weeks: 3, endingAt: now, calendar: calendar)

        XCTAssertEqual(totals.count, 3)
        XCTAssertEqual(totals.map(\.weekStart), [date(2026, 11, 23, hour: 0), date(2026, 11, 30, hour: 0), date(2026, 12, 7, hour: 0)])
        XCTAssertEqual(totals.map(\.distanceMeters), [0, 10_000, 13_000])
        XCTAssertEqual(totals.map(\.runCount), [0, 1, 2])
        XCTAssertEqual(totals[2].duration, 3600)
    }

    func testEmptyWindow() {
        XCTAssertTrue(RunStats.weeklyTotals(for: [], weeks: 0, endingAt: date(2026, 12, 8), calendar: calendar).isEmpty)
    }

    func testFormatting() {
        XCTAssertEqual(RunFormat.duration(1507), "25:07")
        XCTAssertEqual(RunFormat.duration(3723), "1:02:03")
        XCTAssertEqual(RunFormat.kilometers(5020), "5.02")
        XCTAssertEqual(RunFormat.pace(nil), "–:––")
        XCTAssertEqual(run(Date(), km: 6, minutes: 30).pace?.formatted, "5:00")
    }
}
