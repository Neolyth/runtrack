import XCTest
@testable import RunTrackCore

final class EffortScoreTests: XCTestCase {
    private func steady(_ bpm: Double, minutes: Double) -> [HeartRateSample] {
        let start = Date(timeIntervalSince1970: 0)
        return stride(from: 0.0, to: minutes * 60, by: 5).map { HeartRateSample(timestamp: start.addingTimeInterval($0), beatsPerMinute: bpm) }
    }

    func testEasyRunIsModerateAtMost() {
        let score = EffortScore.estimate(heartRates: steady(135, minutes: 40), duration: 2400, distanceMeters: 6500, maxHeartRate: 185, restingHeartRate: 55)
        XCTAssertNotNil(score)
        XCTAssertTrue((3...4).contains(score!), "\(score!)")
    }

    func testThresholdRunIsHard() {
        let score = EffortScore.estimate(heartRates: steady(168, minutes: 30), duration: 1800, distanceMeters: 7000, maxHeartRate: 185, restingHeartRate: 55)
        XCTAssertTrue((7...8).contains(score!), "\(score!)")
    }

    func testLongRunCountsHarderThanShortRunAtSameHeartRate() {
        let short = EffortScore.estimate(heartRates: steady(145, minutes: 30), duration: 1800, distanceMeters: 5000, maxHeartRate: 185, restingHeartRate: 55)!
        let long = EffortScore.estimate(heartRates: steady(145, minutes: 150), duration: 9000, distanceMeters: 25000, maxHeartRate: 185, restingHeartRate: 55)!
        XCTAssertGreaterThanOrEqual(long - short, 2)
    }

    func testIntervalsCountMoreThanTheirAverage() {
        var samples: [HeartRateSample] = []
        let start = Date(timeIntervalSince1970: 0)
        for i in 0..<480 { // 40 minutes, 4 minutes hard / 4 easy
            let hard = (i / 48) % 2 == 1
            samples.append(HeartRateSample(timestamp: start.addingTimeInterval(Double(i) * 5), beatsPerMinute: hard ? 175 : 135))
        }
        let intervals = EffortScore.estimate(heartRates: samples, duration: 2400, distanceMeters: 8000, maxHeartRate: 185, restingHeartRate: 55)!
        let steadyScore = EffortScore.estimate(heartRates: steady(155, minutes: 40), duration: 2400, distanceMeters: 8000, maxHeartRate: 185, restingHeartRate: 55)!
        XCTAssertGreaterThan(intervals, steadyScore)
    }

    func testPaceWithoutHeartRate() {
        // 5:00/km with a 4:30 threshold: steady, moderate.
        let score = EffortScore.estimate(heartRates: [], duration: 3000, distanceMeters: 10000, maxHeartRate: nil, thresholdPace: 270)
        XCTAssertTrue((5...6).contains(score!), "\(score!)")
        XCTAssertNil(EffortScore.estimate(heartRates: [], duration: 3000, distanceMeters: 10000, maxHeartRate: nil))
    }

    func testWithoutMaxHeartRateUsesThePeak() {
        XCTAssertNotNil(EffortScore.estimate(heartRates: steady(150, minutes: 30), duration: 1800, distanceMeters: 5000, maxHeartRate: nil))
    }

    func testBands() {
        XCTAssertEqual(EffortScore.band(for: 3), .easy)
        XCTAssertEqual(EffortScore.band(for: 6), .moderate)
        XCTAssertEqual(EffortScore.band(for: 8), .hard)
        XCTAssertEqual(EffortScore.band(for: 10), .allOut)
    }
}
