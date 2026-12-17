import XCTest
@testable import RunTrackCore

final class RecordsTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A straight run north with one fix per second. `speed` and `height` give meters per
    /// second and height above sea level at each distance.
    func track(meters: Double, start: Date? = nil, bearing: Double = 0, from: GeoPoint? = nil, speed: (Double) -> Double = { _ in 3 }, height: (Double) -> Double = { _ in 100 }) -> [TrackPoint] {
        var points: [TrackPoint] = []
        var d = 0.0, t = 0.0
        let begin = from ?? origin
        let date = start ?? t0
        while d <= meters {
            let p = begin.moved(meters: d, bearing: bearing)
            points.append(TrackPoint(timestamp: date.addingTimeInterval(t), latitude: p.latitude, longitude: p.longitude, altitude: height(d)))
            d += speed(d)
            t += 1
        }
        return points
    }

    func run(_ track: [TrackPoint]) -> RunSummary {
        let profile = TrackProfile(track: track)
        return RunSummary(id: UUID(), startDate: track[0].timestamp, duration: profile.movingSeconds, distanceMeters: profile.distanceMeters)
    }

    // MARK: Grade-adjusted pace

    func testCostCurve() {
        XCTAssertEqual(GradeAdjustment.costFactor(grade: 0), 1)
        XCTAssertGreaterThan(GradeAdjustment.costFactor(grade: 0.05), 1.15)
        XCTAssertGreaterThan(GradeAdjustment.costFactor(grade: 0.10), GradeAdjustment.costFactor(grade: 0.05))
        // Downhill helps, most at about -9 %, and steep downhill helps less again.
        XCTAssertLessThan(GradeAdjustment.costFactor(grade: -0.05), 1)
        XCTAssertLessThan(GradeAdjustment.costFactor(grade: -0.09), GradeAdjustment.costFactor(grade: -0.03))
        XCTAssertGreaterThan(GradeAdjustment.costFactor(grade: -0.25), GradeAdjustment.costFactor(grade: -0.09))
    }

    func testFlatRunHasSamePace() {
        let profile = TrackProfile(track: track(meters: 3000))
        XCTAssertEqual(profile.distanceMeters, 3000, accuracy: 5)
        XCTAssertEqual(profile.flatDistanceMeters, profile.distanceMeters, accuracy: 1)
        XCTAssertEqual(profile.flatPace!.secondsPerKilometer, profile.pace!.secondsPerKilometer, accuracy: 0.5)
    }

    func testUphillRunHasFasterAdjustedPace() {
        // 2 km at 5 % up, slower than on the flat.
        let profile = TrackProfile(track: track(meters: 2000, speed: { _ in 2.6 }, height: { 100 + $0 * 0.05 }))
        XCTAssertEqual(profile.gainMeters, 100, accuracy: 6)
        let pace = profile.pace!.secondsPerKilometer, flat = profile.flatPace!.secondsPerKilometer
        XCTAssertLessThan(flat, pace - 40, "5 % up should be worth well over 40 s/km")
        // Downhill the other way round.
        let down = TrackProfile(track: track(meters: 2000, speed: { _ in 3.4 }, height: { 200 - $0 * 0.05 }))
        XCTAssertGreaterThan(down.flatPace!.secondsPerKilometer, down.pace!.secondsPerKilometer + 10)
    }

    func testNoisyHeightsOnFlatGroundAreSmoothedAway() {
        // GPS height jumping ±4 m from fix to fix on flat ground.
        let profile = TrackProfile(track: track(meters: 3000, height: { 100 + (Int($0 / 3) % 2 == 0 ? 4 : -4) }))
        XCTAssertLessThan(profile.gainMeters, 5)
        XCTAssertEqual(profile.flatDistanceMeters, profile.distanceMeters, accuracy: 30)
    }

    func testPausesDoNotCount() {
        var points = track(meters: 1000)
        // Stand still for 2 minutes at the end of the first half, then go on.
        let half = points.count / 2
        points = points.enumerated().map { i, p in
            var p = p
            if i > half { p.timestamp = p.timestamp.addingTimeInterval(120) }
            return p
        }
        let profile = TrackProfile(track: points)
        XCTAssertEqual(profile.movingSeconds, Double(points.count - 1), accuracy: 2)
    }

    func testScalesToMeasuredDistance() {
        let profile = TrackProfile(track: track(meters: 4900), measuredDistance: 5010)
        XCTAssertEqual(profile.distanceMeters, 5010, accuracy: 1)
        XCTAssertNotNil(profile.fastest(over: 5000))
        // Far off: GPS is trusted.
        XCTAssertEqual(TrackProfile(track: track(meters: 4000), measuredDistance: 6000).distanceMeters, 4000, accuracy: 5)
    }

    // MARK: Best efforts

    func testFastestKilometerInsideARun() {
        // 3 km: the middle km is run at 4 m/s, the rest at 3 m/s.
        let profile = TrackProfile(track: track(meters: 3000, speed: { $0 >= 1000 && $0 < 2000 ? 4 : 3 }))
        let best = profile.fastest(over: 1000)!
        XCTAssertEqual(best.actual.seconds, 250, accuracy: 3)
        XCTAssertEqual(best.actual.startMeters, 1000, accuracy: 10)
        let all = profile.bestEfforts()
        XCTAssertNotNil(all[.kilometer])
        XCTAssertNotNil(all[.mile])
        XCTAssertNil(all[.k5])
    }

    func testFlatBestCanBeAHillyStretch() {
        // A flat fast km, then a slower km up a 6 % hill that is the bigger effort.
        let profile = TrackProfile(track: track(meters: 2400, speed: { $0 < 1200 ? 3.5 : 3.0 }, height: { $0 < 1200 ? 100 : 100 + ($0 - 1200) * 0.06 }))
        let best = profile.fastest(over: 1000)!
        XCTAssertLessThan(best.actual.startMeters, 300)
        XCTAssertGreaterThan(best.flat.startMeters, 1100)
        XCTAssertLessThan(best.flat.flatSeconds, best.actual.seconds)
    }

    // MARK: Climbs and segments

    func testFindsAClimb() {
        // 1 km flat, 600 m at 6 % up, 1 km flat.
        let profile = TrackProfile(track: track(meters: 2600, height: { d in d < 1000 ? 100 : d < 1600 ? 100 + (d - 1000) * 0.06 : 136 }))
        let climbs = profile.climbs()
        XCTAssertEqual(climbs.count, 1)
        XCTAssertEqual(climbs[0].start, 1000, accuracy: 50)
        XCTAssertEqual(climbs[0].end, 1600, accuracy: 50)
        // Too gentle or too short is no climb.
        XCTAssertTrue(TrackProfile(track: track(meters: 2000, height: { 100 + $0 * 0.01 })).climbs().isEmpty)
        XCTAssertTrue(TrackProfile(track: track(meters: 1000, height: { d in d < 500 ? 100 : d < 600 ? 100 + (d - 500) * 0.1 : 110 })).climbs().isEmpty)
    }

    func testMatchesASegmentAndTimesIt() {
        let first = TrackProfile(track: track(meters: 3000))
        let segment = Segment.from(first, start: 1000, end: 2000, name: "Middle", kind: .custom)!
        XCTAssertEqual(segment.distanceMeters, 1000, accuracy: 1)

        // Another run along the same road, faster on the segment, with GPS a little off to the side.
        let east = origin.moved(meters: 8, bearing: 90)
        let second = TrackProfile(track: track(meters: 3000, from: east, speed: { $0 >= 1000 && $0 < 2000 ? 4 : 3 }))
        let efforts = second.efforts(on: segment)
        XCTAssertEqual(efforts.count, 1)
        XCTAssertEqual(efforts[0].seconds, 250, accuracy: 4)

        // The opposite direction does not count.
        let back = TrackProfile(track: track(meters: 3000, bearing: 180, from: origin.moved(meters: 3000, bearing: 0)))
        XCTAssertTrue(back.efforts(on: segment).isEmpty)

        // A run that turns off halfway does not count.
        var turnOff = track(meters: 1500)
        let corner = turnOff.last!.geoPoint
        turnOff += track(meters: 800, start: turnOff.last!.timestamp.addingTimeInterval(1), bearing: 90, from: corner)
        XCTAssertTrue(TrackProfile(track: turnOff).efforts(on: segment).isEmpty)

        // Far away: nothing.
        let elsewhere = TrackProfile(track: track(meters: 3000, from: origin.moved(meters: 5000, bearing: 90)))
        XCTAssertTrue(elsewhere.efforts(on: segment).isEmpty)
    }

    func testTwoLapsGiveTwoEfforts() {
        // Out 1 km and back, twice, on a 1 km segment going north.
        let lap = track(meters: 1000)
        var points: [TrackPoint] = []
        var time = t0
        for _ in 0..<2 {
            let out = track(meters: 1000, start: time)
            let back = track(meters: 1000, start: out.last!.timestamp.addingTimeInterval(1), bearing: 180, from: out.last!.geoPoint)
            points += out + back
            time = back.last!.timestamp.addingTimeInterval(1)
        }
        let segment = Segment.from(TrackProfile(track: lap), start: 100, end: 900, name: "Lap", kind: .custom)!
        XCTAssertEqual(TrackProfile(track: points).efforts(on: segment).count, 2)
    }

    func testRouteBecomesASegment() {
        var points: [RoutePoint] = []
        for i in 0...100 { let p = origin.moved(meters: Double(i) * 10, bearing: 0); points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude, elevation: 100)) }
        let route = Route(name: "Park", points: points, isLoop: false, source: "test")
        let segment = Segment.from(route)!
        XCTAssertEqual(segment.kind, .route)
        XCTAssertEqual(segment.routeID, route.id)
        XCTAssertEqual(segment.points.count, 51)
        XCTAssertEqual(TrackProfile(track: track(meters: 1200)).efforts(on: segment).count, 1)
    }

    // MARK: Record book

    func testRecordsAndMedals() {
        let day: TimeInterval = 86_400
        // Three 5 km runs on the same road: 3.0 m/s, then 3.3 m/s (record), then 3.1 m/s (second best).
        let speeds = [3.0, 3.3, 3.1]
        var analyses: [UUID: RunAnalysis] = [:]
        var segments: [Segment] = []
        var runs: [RunSummary] = []
        for (i, speed) in speeds.enumerated() {
            let points = track(meters: 5100, start: t0.addingTimeInterval(Double(i) * day), speed: { _ in speed }, height: { d in d < 2000 ? 100 : d < 2500 ? 100 + (d - 2000) * 0.06 : 130 })
            let summary = run(points)
            runs.append(summary)
            let result = RunAnalyzer.analyze(run: summary, track: points, segments: segments)
            segments += result.newClimbs
            analyses[summary.id] = result.analysis
        }
        // The climb was found once and timed on every run.
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(segments[0].kind, .climb)
        let book = RecordBook(analyses: analyses, segments: segments, runs: runs)
        XCTAssertEqual(book.effortCount(on: segments[0]), 3)

        let fiveK = book.ranking(for: .k5)
        XCTAssertEqual(fiveK.map(\.runID), [runs[1].id, runs[2].id, runs[0].id])
        XCTAssertEqual(fiveK.map(\.rankAtTheTime), [1, 2, 1])

        let medals = book.achievements(for: runs[1].id)
        XCTAssertTrue(medals.contains { $0.kind == .distance(.k5) && $0.isRecord && ($0.improvement ?? 0) > 100 })
        XCTAssertTrue(medals.contains { $0.kind == .segment(segments[0].id) && $0.isRecord })
        XCTAssertTrue(book.achievements(for: runs[2].id).contains { $0.kind == .distance(.k5) && $0.rankAtTheTime == 2 })

        // The first run's records were only "first time" records.
        let recent = book.recentRecords(since: t0)
        XCTAssertFalse(recent.contains { $0.runID == runs[0].id })
        XCTAssertTrue(recent.contains { $0.runID == runs[1].id })

        // A run deleted from Health drops out.
        let fewer = RecordBook(analyses: analyses, segments: segments, runs: [runs[0], runs[2]])
        XCTAssertEqual(fewer.ranking(for: .k5).first?.runID, runs[2].id)
        XCTAssertEqual(book.mostClimb.map(\.gainMeters) ?? 0, 30, accuracy: 6)
    }

    func testAnalysisSurvivesSaving() throws {
        let points = track(meters: 2000)
        let result = RunAnalyzer.analyze(run: run(points), track: points, segments: [])
        let data = try JSONEncoder().encode([result.analysis.runID: result.analysis])
        let back = try JSONDecoder().decode([UUID: RunAnalysis].self, from: data)
        XCTAssertEqual(back[result.analysis.runID], result.analysis)
    }

    func testRunWithoutTrack() {
        let summary = RunSummary(id: UUID(), startDate: t0, duration: 1800, distanceMeters: 5000)
        let result = RunAnalyzer.analyze(run: summary, track: [], segments: [])
        XCTAssertFalse(result.analysis.hasTrack)
        XCTAssertTrue(result.newClimbs.isEmpty)
    }
}
