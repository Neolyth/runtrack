import XCTest
@testable import RunTrackCore

final class RunTrackerTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    /// Degrees of latitude per meter, near enough for tests.
    let degPerMeter = 1.0 / 111_195.0

    /// A point `meters` north of the origin, `seconds` after t0.
    func point(_ meters: Double, _ seconds: Double, altitude: Double = 100, accuracy: Double = 5) -> TrackPoint {
        TrackPoint(timestamp: t0.addingTimeInterval(seconds), latitude: 50 + meters * degPerMeter, longitude: 8, altitude: altitude, horizontalAccuracy: accuracy)
    }

    func testAccumulatesDistance() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        for i in 0...10 { tracker.add(point(Double(i) * 30, Double(i) * 10)) }
        XCTAssertEqual(tracker.distanceMeters, 300, accuracy: 1)
        XCTAssertEqual(tracker.elapsed(at: t0.addingTimeInterval(100)), 100)
        XCTAssertEqual(tracker.points.count, 11)
    }

    func testIgnoresFixesBeforeStart() {
        var tracker = RunTracker()
        XCTAssertFalse(tracker.add(point(0, 0)))
        XCTAssertEqual(tracker.points.count, 0)
    }

    func testIgnoresInaccurateFixes() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        tracker.add(point(0, 0))
        XCTAssertFalse(tracker.add(point(30, 10, accuracy: 80)))
        XCTAssertFalse(tracker.add(point(30, 10, accuracy: -1)))
        tracker.add(point(60, 20))
        XCTAssertEqual(tracker.distanceMeters, 60, accuracy: 1)
    }

    func testIgnoresImpossibleJumps() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        tracker.add(point(0, 0))
        XCTAssertFalse(tracker.add(point(500, 5)))
        tracker.add(point(30, 10))
        XCTAssertEqual(tracker.distanceMeters, 30, accuracy: 1)
    }

    func testPauseExcludesTimeAndDistance() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        tracker.add(point(0, 0))
        tracker.add(point(100, 30))
        tracker.pause(at: t0.addingTimeInterval(30))
        XCTAssertFalse(tracker.add(point(150, 60)))
        tracker.resume(at: t0.addingTimeInterval(90))
        // Walked 200 m while paused: must not count.
        tracker.add(point(300, 90))
        tracker.add(point(400, 120))
        tracker.finish(at: t0.addingTimeInterval(120))

        XCTAssertEqual(tracker.state, .finished)
        XCTAssertEqual(tracker.distanceMeters, 200, accuracy: 1)
        XCTAssertEqual(tracker.elapsed(at: t0.addingTimeInterval(500)), 60)
        XCTAssertEqual(tracker.pauses.count, 1)
        XCTAssertEqual(tracker.pauses.first?.duration, 60)
        XCTAssertEqual(tracker.endDate, t0.addingTimeInterval(120))
    }

    func testFinishWhilePausedClosesThePause() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        tracker.pause(at: t0.addingTimeInterval(40))
        tracker.finish(at: t0.addingTimeInterval(100))
        XCTAssertEqual(tracker.elapsed(at: t0.addingTimeInterval(100)), 40)
        XCTAssertEqual(tracker.pauses.count, 1)
    }

    func testSplitsAtEachKilometer() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        // 2.5 km at a steady 5:00/km: 100 m every 30 s.
        for i in 0...25 { tracker.add(point(Double(i) * 100, Double(i) * 30)) }
        XCTAssertEqual(tracker.splits.count, 2)
        XCTAssertEqual(tracker.splits[0].kilometer, 1)
        XCTAssertEqual(tracker.splits[0].seconds, 300, accuracy: 2)
        XCTAssertEqual(tracker.splits[1].seconds, 300, accuracy: 2)
        XCTAssertEqual(tracker.averagePace(at: t0.addingTimeInterval(750))?.formatted, "5:00")
    }

    func testClimbIgnoresSmallNoise() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        let altitudes: [Double] = [100, 101, 100, 102, 105, 110, 108, 104, 109]
        for (i, altitude) in altitudes.enumerated() {
            tracker.add(point(Double(i) * 30, Double(i) * 10, altitude: altitude))
        }
        // 100 -> 105 (+5), -> 110 (+5), down to 104, -> 109 (+5).
        XCTAssertEqual(tracker.elevationGainMeters, 15, accuracy: 0.01)
    }

    func testNoPaceUntilSomeDistance() {
        var tracker = RunTracker()
        tracker.start(at: t0)
        XCTAssertNil(tracker.averagePace(at: t0.addingTimeInterval(10)))
    }

    func testSplitsFromTrackSkipPauses() {
        // 1 km at 5:00/km with a fix every 3 s, a 2 minute stop, then another 1.2 km at the same pace.
        var points: [TrackPoint] = []
        for i in 0...100 { points.append(point(Double(i) * 10, Double(i) * 3)) }
        for i in 1...120 { points.append(point(1000 + Double(i) * 10, 420 + Double(i) * 3)) }
        let splits = RunStats.splits(for: points)
        XCTAssertEqual(splits.map(\.kilometer), [1, 2])
        XCTAssertEqual(splits.first?.seconds ?? 0, 300, accuracy: 2)
        XCTAssertEqual(splits.last?.seconds ?? 0, 300, accuracy: 2)
        XCTAssertTrue(RunStats.splits(for: []).isEmpty)
    }
}
