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

    func testLineKeepsTheWholeCourse() {
        let line = ReplayLine(profile: TrackProfile(track: north(seconds: 600)))
        XCTAssertEqual(line.vertices.first?.fraction, 0)
        XCTAssertEqual(line.vertices.last?.fraction, 1)
        XCTAssertEqual(line.vertices.count, 201, accuracy: 2)
        // Straight down, everything is in front of the camera.
        let above = ReplayLine.Camera(center: GeoPoint(latitude: 52 + 900 * degree, longitude: 13), distance: 3000, pitch: 0, heading: 0)
        XCTAssertEqual(line.parts(seenBy: above), [line.vertices])
    }

    func testLineIsCutBehindTheCamera() throws {
        let line = ReplayLine(profile: TrackProfile(track: north(seconds: 1200)))
        // Looking north from the south, 1000 m away from the runner at 2400 m.
        let chase = ReplayLine.Camera(center: GeoPoint(latitude: 52 + 2400 * degree, longitude: 13), distance: 1000, pitch: 60, heading: 0)
        let parts = line.parts(seenBy: chase)
        XCTAssertEqual(parts.count, 1)
        // The camera is 866 m back, and points right below it still count as in front of a tilted camera.
        XCTAssertEqual(try XCTUnwrap(parts.first?.first).fraction * 3600, 2400 - 850 / 0.866, accuracy: 12)
        XCTAssertEqual(parts.first?.last?.fraction, 1)
        // Looking back south, the finish side is behind instead.
        var back = chase
        back.heading = 180
        XCTAssertEqual(line.parts(seenBy: back).first?.first?.fraction, 0)
        XCTAssertLessThan(try XCTUnwrap(line.parts(seenBy: back).first?.last).fraction, 1)
    }

    func testLongCourseIsThinnedOutFarAway() {
        let line = ReplayLine(profile: TrackProfile(track: north(seconds: 14_000)))
        let overview = ReplayLine.Camera(center: GeoPoint(latitude: 52, longitude: 13), distance: 1200, pitch: 0, heading: 0)
        let count = line.parts(seenBy: overview).reduce(0) { $0 + $1.count }
        XCTAssertGreaterThan(line.vertices.count, 4000)
        XCTAssertLessThan(count, 600)
    }

    func testHeightAndBack() throws {
        let camera = ReplayLine.Camera(center: GeoPoint(latitude: 49.4, longitude: 8.7), distance: 1200, pitch: 62, heading: 130)
        let point = GeoPoint(latitude: 49.402, longitude: 8.703)
        XCTAssertEqual(camera.levelPoint(for: point, height: 0), point)
        // A pinhole camera, 900 points of focal length, looking at the middle of the screen.
        func project(_ ground: GeoPoint) -> (x: Double, y: Double) {
            let north = (ground.latitude - camera.center.latitude) * 111_195
            let east = (ground.longitude - camera.center.longitude) * 111_195 * cos(camera.center.latitude * .pi / 180)
            let angle = camera.heading * .pi / 180, pitch = camera.pitch * .pi / 180
            let ahead = north * cos(angle) + east * sin(angle), right = east * cos(angle) - north * sin(angle)
            let depth = camera.distance + ahead * sin(pitch)
            return (200 + 900 * right / depth, 400 - 900 * ahead * cos(pitch) / depth)
        }
        for height in [-150.0, 40, 300] {
            let seen = project(camera.levelPoint(for: point, height: height))
            XCTAssertEqual(try XCTUnwrap(camera.height(of: point, seenAt: seen, project: project)), height, accuracy: 1)
        }
        // Somewhere no height of this point can be.
        XCTAssertNil(camera.height(of: point, seenAt: (900, 400), project: project))
        // Straight down, something high appears further from the middle.
        let above = ReplayLine.Camera(center: GeoPoint(latitude: 52, longitude: 13), distance: 1000, pitch: 0, heading: 0)
        let north = GeoPoint(latitude: 52 + 100 * degree, longitude: 13)
        XCTAssertEqual(above.levelPoint(for: north, height: 500).latitude, 52 + 200 * degree, accuracy: 1e-6)
    }

    /// Three kilometers north, climbing 10 m for every 100 m.
    func hills() -> ReplayLine {
        var track = north(seconds: 1000)
        for i in track.indices { track[i].altitude = 40 + Double(i) * 0.3 }
        return ReplayLine(profile: TrackProfile(track: track))
    }

    func testLearnsTheHills() {
        let line = hills()
        var ground = ReplayGround(line: line, meters: 3000)
        let markers = ground.markers
        func height(_ i: Int) -> Double { ground.height(at: markers[i].fraction, elevation: markers[i].elevation) }
        XCTAssertEqual(markers.count, 60, accuracy: 6)
        XCTAssertEqual(height(30), 0, "nothing known yet")
        // The map puts everything 25 m lower than recorded.
        ground.learn([0: markers[0].elevation - 25, 10: markers[10].elevation - 25], weight: 1)
        XCTAssertEqual(height(5), markers[5].elevation - 25, accuracy: 0.01)
        // Far ahead and never seen: the recorded heights tell.
        XCTAssertEqual(height(50), markers[50].elevation - 25, accuracy: 0.01)
        // The map's level rises by 80 m: everything looks lower, also what is out of sight.
        ground.learn([10: markers[10].elevation - 105, 20: markers[20].elevation - 105], weight: 0.3)
        XCTAssertEqual(height(0), markers[0].elevation - 105, accuracy: 0.01)
        XCTAssertEqual(height(20), markers[20].elevation - 105, accuracy: 0.01)
    }

    func testForgetsWhatItSawBeforeTheHillsLoaded() {
        var ground = ReplayGround(line: hills(), meters: 3000)
        let markers = ground.markers
        // At first the map is flat.
        ground.learn(Dictionary(uniqueKeysWithValues: (0...40).map { ($0, 0.0) }), weight: 1)
        // Then the hills are there, but only the start is still in sight.
        for _ in 0..<40 {
            ground.learn(Dictionary(uniqueKeysWithValues: (0...5).map { ($0, markers[$0].elevation) }), weight: 0.3)
        }
        let start = ground.height(at: 0, elevation: markers[0].elevation)
        XCTAssertEqual(ground.height(at: markers[40].fraction, elevation: markers[40].elevation) - start,
                       markers[40].elevation - markers[0].elevation, accuracy: 0.5)
    }

    func testSingleWrongMarkersDoNotBendTheLine() {
        var ground = ReplayGround(line: hills(), meters: 3000)
        let markers = ground.markers
        var seen = Dictionary(uniqueKeysWithValues: (0...20).map { ($0, markers[$0].elevation) })
        seen[7] = markers[7].elevation + 260
        ground.learn(seen, weight: 1)
        XCTAssertEqual(ground.height(at: markers[7].fraction, elevation: markers[7].elevation), markers[7].elevation, accuracy: 15.1)
        XCTAssertEqual(ground.height(at: markers[8].fraction, elevation: markers[8].elevation), markers[8].elevation, accuracy: 0.01)
    }

    func testRunWithoutHeightsGoesByTheMarkers() {
        var ground = ReplayGround(line: ReplayLine(profile: TrackProfile(track: north(seconds: 1000))), meters: 3000)
        ground.learn([0: 0, 10: 100, 20: 200], weight: 1)
        XCTAssertEqual(ground.height(at: ground.markers[20].fraction, elevation: 40), 200, accuracy: 0.01)
    }
}
