import XCTest
@testable import RunTrackCore

final class RunReplayTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_790_000_000)
    /// Degrees of latitude per meter.
    let degree = 1 / 111_194.93

    /// Straight north at 3 m/s, one fix a second.
    func north(seconds: Int, from offset: Int = 0, startMeters: Double = 0) -> [TrackPoint] {
        (0...seconds).map { s in
            TrackPoint(timestamp: start.addingTimeInterval(Double(offset + s)), latitude: 52 + (startMeters + Double(s) * 3) * degree,
                       longitude: 13, altitude: 40)
        }
    }

    func testFollowsTheRunner() throws {
        let replay = try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 600))))
        XCTAssertEqual(replay.duration, 600, accuracy: 0.01)
        let middle = replay.frame(at: 300.5)
        XCTAssertEqual(middle.meters, 901.5, accuracy: 0.5)
        XCTAssertEqual(middle.position.latitude, 52 + 901.5 * degree, accuracy: 1e-6)
        XCTAssertEqual(middle.lineFraction, 0.5008, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(middle.pace).secondsPerKilometer, 333.3, accuracy: 1)
        XCTAssertEqual(middle.heading, 0, accuracy: 0.1)
        XCTAssertNil(middle.heartRate)
    }

    func testStaysInsideTheRun() throws {
        let replay = try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 600))))
        XCTAssertEqual(replay.frame(at: -5), replay.frame(at: 0))
        XCTAssertEqual(replay.frame(at: 9999), replay.frame(at: 600))
        XCTAssertEqual(replay.frame(at: 0).lineFraction, 0)
        XCTAssertEqual(replay.frame(at: 600).lineFraction, 1, accuracy: 1e-9)
        XCTAssertEqual(replay.frame(at: 600).heading, 0, accuracy: 0.1)
    }

    func testSkipsPauses() throws {
        // Five minutes of standing still in the middle.
        let track = north(seconds: 200) + north(seconds: 200, from: 500, startMeters: 600)
        let beats = [HeartRateSample(timestamp: start.addingTimeInterval(100), beatsPerMinute: 140),
                     HeartRateSample(timestamp: start.addingTimeInterval(600), beatsPerMinute: 160)]
        let replay = try XCTUnwrap(RunReplay(profile: TrackProfile(track: track), heartRates: beats))
        XCTAssertEqual(replay.duration, 400, accuracy: 0.01)
        // Heart rate goes by the clock, pauses included: moving second 300 is second 600.
        XCTAssertEqual(replay.frame(at: 100).heartRate, 140)
        XCTAssertEqual(replay.frame(at: 300).heartRate, 160)
        XCTAssertNil(replay.frame(at: 5).heartRate, "the closest reading is more than a minute away")
    }

    func testMeasuredDistanceIsShown() throws {
        let replay = try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 600), measuredDistance: 1850)))
        XCTAssertEqual(replay.frame(at: 600).meters, 1850, accuracy: 0.01)
        XCTAssertEqual(replay.frame(at: 600).lineFraction, 1, accuracy: 1e-9)
    }

    func testNothingToReplay() {
        XCTAssertNil(RunReplay(profile: TrackProfile(track: [])))
        XCTAssertNil(RunReplay(profile: TrackProfile(track: north(seconds: 5))))
    }

    func testPlaybackLength() throws {
        XCTAssertEqual(try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 600)))).playbackSeconds, 25)
        XCTAssertEqual(try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 3333)))).playbackSeconds, 60, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 12_000)))).playbackSeconds, 90)
    }

    func testElevationOutline() throws {
        var track = north(seconds: 600)
        for i in track.indices { track[i].altitude = Double(i) / 10 }
        let outline = try XCTUnwrap(RunReplay(profile: TrackProfile(track: track))).elevations(count: 5)
        XCTAssertEqual(outline.count, 5)
        XCTAssertEqual(outline[2], 30, accuracy: 0.5)
        XCTAssertEqual(outline, outline.sorted())
    }

    func testCameraTurnsTheShortWay() throws {
        let replay = try XCTUnwrap(RunReplay(profile: TrackProfile(track: north(seconds: 600))))
        var from = replay.frame(at: 0), to = from
        from.heading = 350
        to.heading = 10
        var camera = ChaseCamera(at: from)
        camera.follow(to, seconds: 0)
        XCTAssertEqual(camera.heading, 350)
        for _ in 0..<30 {
            camera.follow(to, seconds: 1.0 / 60)
            XCTAssertTrue(camera.heading >= 350 || camera.heading <= 10, "\(camera.heading)")
        }
        for _ in 0..<600 { camera.follow(to, seconds: 1.0 / 60) }
        XCTAssertEqual(camera.heading, 10, accuracy: 0.1)
    }
}
