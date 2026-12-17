import XCTest
@testable import RunTrackCore

final class MonthReviewTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func day(_ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: 18))!
    }

    func run(_ m: Int, _ d: Int, km: Double, pace: Double = 360, hr: Double? = 150) -> RunSummary {
        RunSummary(id: UUID(), startDate: day(m, d), duration: km * pace, distanceMeters: km * 1000, averageHeartRate: hr)
    }

    func testRecapCountsTheMonth() {
        let runs = [
            run(10, 30, km: 5),
            run(11, 2, km: 6), run(11, 3, km: 8), run(11, 4, km: 5, pace: 330),
            run(11, 9, km: 12), run(11, 16, km: 6), run(11, 30, km: 10),
            run(12, 1, km: 7),
        ]
        let month = MonthReview.lastFullMonth(before: day(12, 3), calendar: calendar)
        XCTAssertEqual(calendar.component(.month, from: month), 11)
        let recap = MonthReview.recap(month: month, runs: runs, plan: nil, records: ["5K record"], climb: [runs[4].id: 120], now: day(12, 3), calendar: calendar)
        XCTAssertEqual(recap.runs, 6)
        XCTAssertEqual(recap.kilometers, 47)
        XCTAssertEqual(recap.activeDays, 6)
        XCTAssertEqual(recap.longestStreakDays, 3)
        XCTAssertEqual(recap.longestRunKm, 12)
        XCTAssertEqual(recap.fastestPace, 330)
        XCTAssertEqual(recap.climbMeters, 120)
        XCTAssertEqual(recap.daysInMonth, 30)
        XCTAssertEqual(recap.runDays, [2, 3, 4, 9, 16, 30])
        XCTAssertEqual(recap.previousKilometers, 5)
        XCTAssertEqual(recap.changePercent, 840)
        XCTAssertEqual(recap.weeklyKm.reduce(0, +), 47, accuracy: 0.01)
        // Nov 2026 starts on a Sunday: weeks of Oct 26, Nov 2, 9, 16, 23, 30.
        XCTAssertEqual(recap.weeklyKm.count, 6)
        XCTAssertEqual(recap.favoriteWeekday, 1) // Monday: Nov 2, 9, 16, 30
        XCTAssertTrue(MonthReview.coachRequest(for: recap).contains("November 2026"))
        let text = MonthReview.offlineText(for: recap)
        XCTAssertTrue(text.contains("6 runs and 47.0 km on 6 days"), text)
        XCTAssertTrue(text.contains("840% more"), text)
        XCTAssertTrue(text.contains("5K record"), text)
    }
}
