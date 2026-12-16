import XCTest
@testable import RunTrackCore

final class DuplicatesTests: XCTestCase {
    let base = Date(timeIntervalSince1970: 1_800_000_000)

    func run(_ minutesAfter: Double, km: Double, minutes: Double, source: String, hr: Double? = nil) -> RunSummary {
        RunSummary(id: UUID(), startDate: base.addingTimeInterval(minutesAfter * 60), duration: minutes * 60,
                   distanceMeters: km * 1000, averageHeartRate: hr, sourceName: source)
    }

    func testSameRunFromThreeAppsBecomesOne() {
        let watch = run(0, km: 10, minutes: 55, source: "Charles's Apple Watch", hr: 150)
        let strava = run(0.5, km: 10.05, minutes: 54, source: "Strava")
        let runna = run(1, km: 9.9, minutes: 55, source: "Runna")
        let otherDay = run(24 * 60, km: 6, minutes: 33, source: "Strava")
        let result = RunStats.mergeDuplicates([strava, otherDay, runna, watch])
        XCTAssertEqual(result.runs.count, 2)
        XCTAssertEqual(result.duplicates.count, 1)
        XCTAssertEqual(result.duplicates[0].kept.id, watch.id)
        XCTAssertEqual(result.duplicates[0].dropped.count, 2)
        XCTAssertEqual(result.runs.first?.id, otherDay.id) // newest first
    }

    func testKeptCopyGetsHeartRateFromAnother() {
        let a = run(0, km: 8, minutes: 45, source: "Runna")
        let b = run(2, km: 8, minutes: 44, source: "Strava", hr: 148)
        let result = RunStats.mergeDuplicates([a, b])
        XCTAssertEqual(result.runs.count, 1)
        XCTAssertEqual(result.runs[0].averageHeartRate, 148)
    }

    func testTwoRunsOnTheSameDayStaySeparate() {
        let morning = run(0, km: 5, minutes: 28, source: "Apple Watch")
        let evening = run(10 * 60, km: 5, minutes: 28, source: "Apple Watch")
        // A warm-up logged separately right before a race, a different distance.
        let warmup = run(10 * 60 - 20, km: 2, minutes: 12, source: "Apple Watch")
        XCTAssertEqual(RunStats.mergeDuplicates([morning, evening, warmup]).runs.count, 3)
    }
}
