import XCTest
@testable import RunTrackCore

final class PaceTests: XCTestCase {
    func testFormatsMinutesAndSeconds() {
        XCTAssertEqual(Pace(secondsPerKilometer: 315).formatted, "5:15")
        XCTAssertEqual(Pace(secondsPerKilometer: 240).formatted, "4:00")
    }

    func testRoundsUpAcrossTheMinute() {
        XCTAssertEqual(Pace(secondsPerKilometer: 299.6).formatted, "5:00")
    }

    func testPaceFromDistanceAndTime() {
        XCTAssertEqual(Pace(meters: 5000, seconds: 1500)?.secondsPerKilometer, 300)
    }

    func testNoPaceWithoutDistance() {
        XCTAssertNil(Pace(meters: 0, seconds: 60))
    }
}
