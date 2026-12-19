import XCTest
@testable import RunTrackCore

/// Guidance that starts wherever the runner is, finds a new way when they keep off the route,
/// and does not miss sharp turns.
final class RouteAdaptTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// A point `east` and `north` meters from the origin.
    func at(_ east: Double, _ north: Double) -> GeoPoint {
        origin.moved(meters: north, bearing: 0).moved(meters: east, bearing: 90)
    }

    func fix(_ p: GeoPoint, _ seconds: Double) -> TrackPoint {
        TrackPoint(timestamp: t0.addingTimeInterval(seconds), latitude: p.latitude, longitude: p.longitude)
    }

    /// Points every `step` meters along straight lines through the corners.
    func line(_ corners: [(Double, Double)], step: Double = 10) -> [RoutePoint] {
        var result: [RoutePoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let length = hypot(b.0 - a.0, b.1 - a.1)
            let n = max(1, Int((length / step).rounded()))
            for i in (result.isEmpty ? 0 : 1)...n {
                let f = Double(i) / Double(n)
                let p = at(a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f)
                result.append(RoutePoint(latitude: p.latitude, longitude: p.longitude))
            }
        }
        return result
    }

    /// A ladder of paths: two streets 1 km long running north, 200 m apart, joined every 200 m.
    func ladder(for route: Route) -> PathNetwork {
        var nodes: [GeoPoint] = []
        var ways: [[Int]] = []
        for x in [0.0, 200.0] {
            let first = nodes.count
            for y in stride(from: 0.0, through: 1000, by: 50) { nodes.append(at(x, y)) }
            ways.append(Array(first..<nodes.count))
        }
        // Each street has 21 nodes, one every 50 m; rungs join node k of each.
        for k in stride(from: 0, through: 20, by: 4) { ways.append([k, 21 + k]) }
        return PathNetwork(routeID: route.id, routeMeters: route.distanceMeters, nodes: nodes, ways: ways)
    }

    /// Runs through the points at 3 m/s, a fix every 10 m, and collects the cues.
    func run(_ guide: inout RouteGuide, through corners: [(Double, Double)], from time: inout Double) -> [GuidanceCue] {
        var cues: [GuidanceCue] = []
        for p in line(corners) {
            cues += guide.update(with: fix(p.geoPoint, time))
            time += 10.0 / 3
        }
        return cues
    }

    func isOffRoute(_ cue: GuidanceCue) -> Bool { if case .offRoute = cue { return true } else { return false } }

    // MARK: Starting anywhere

    func testLoopStartsWhereTheRunnerIs() {
        // A 400 m square, run clockwise from its south-west corner; the runner starts halfway up the east side.
        let loop = Route(name: "Square", points: line([(0, 0), (0, 400), (400, 400), (400, 0), (0, 0)]), isLoop: true, source: "test")
            .withDetectedTurns()
        var guide = RouteGuide(route: loop)
        var time = 0.0
        let first = guide.update(with: fix(at(400, 200), time))
        XCTAssertEqual(first.first, .started(routeMeters: loop.distanceMeters, metersToStart: nil))
        XCTAssertFalse(guide.status.isApproaching)
        XCTAssertEqual(guide.status.remainingMeters, 1600, accuracy: 10)
        XCTAssertEqual(guide.route.start?.distance(to: at(400, 200)) ?? 99, 0, accuracy: 2)

        // Round the whole loop, back to where the runner started.
        time += 3
        let cues = run(&guide, through: [(400, 190), (400, 0), (0, 0), (0, 400), (400, 400), (400, 200)], from: &time)
        XCTAssertFalse(cues.contains(where: isOffRoute), "\(cues)")
        XCTAssertEqual(cues.filter { if case .now = $0 { return true } else { return false } }.count, 4, "\(cues)")
        XCTAssertEqual(cues.last, .finished)
    }

    func testRunnerAwayFromTheRouteIsLedThereAlongThePaths() {
        // The route runs up the west street; the runner starts on the east street, 200 m away.
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test").withDetectedTurns()
        var guide = RouteGuide(route: route, network: ladder(for: route))
        var time = 0.0
        let cues = guide.update(with: fix(at(200, 10), time))
        XCTAssertTrue(cues.contains(.approach(meters: 200)), "\(cues)")
        XCTAssertFalse(guide.status.isApproaching)
        // The way leads south 10 m to the rung, west along it, then up the route.
        XCTAssertEqual(guide.route.distanceMeters, 10 + 200 + 1000, accuracy: 15)
        XCTAssertEqual(guide.status.nextTurn?.kind, .right)
        time += 3
        let rest = run(&guide, through: [(200, 0), (0, 0), (0, 1000)], from: &time)
        XCTAssertFalse(rest.contains(where: isOffRoute), "\(rest)")
        XCTAssertEqual(rest.last, .finished)
    }

    func testLoopFromAwayEndsWhereTheRunnerStarted() {
        let loop = Route(name: "Square", points: line([(0, 0), (0, 400), (-400, 400), (-400, 0), (0, 0)]), isLoop: true, source: "test")
            .withDetectedTurns()
        var guide = RouteGuide(route: loop, network: ladder(for: loop))
        _ = guide.update(with: fix(at(200, 200), 0))
        // There, round the loop, and back.
        XCTAssertEqual(guide.route.distanceMeters, 200 + 1600 + 200, accuracy: 15)
        XCTAssertEqual(guide.route.points.last?.geoPoint.distance(to: at(200, 200)) ?? 99, 0, accuracy: 2)
    }

    func testWithoutPathsTheRunnerIsToldWhereTheRouteIs() {
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test").withDetectedTurns()
        var guide = RouteGuide(route: route)
        var cues: [GuidanceCue] = []
        var time = 0.0
        // Walking north, 300 m east of the route, for a few minutes.
        for i in 0..<60 {
            cues += guide.update(with: fix(at(300, Double(i) * 10), time))
            time += 5
        }
        guard case let .started(length, toStart)? = cues.first else { return XCTFail("\(cues)") }
        XCTAssertEqual(length, 1000, accuracy: 1)
        XCTAssertEqual(toStart ?? 0, 300, accuracy: 1)
        let directions = cues.filter { if case .routeDirection = $0 { return true } else { return false } }
        XCTAssertEqual(directions.first, .routeDirection(side: .left, meters: 300))
        XCTAssertEqual(directions.count, 3, "said now and then, not all the time")
        XCTAssertEqual(guide.status.directionToTarget ?? 0, -90, accuracy: 10)
        XCTAssertNotNil(guide.status.target)
        // Reaching it.
        let joined = guide.update(with: fix(at(5, 600), time))
        XCTAssertFalse(guide.status.isApproaching, "\(joined)")
        XCTAssertEqual(guide.status.progressMeters, 600, accuracy: 10)
    }

    // MARK: Choosing another way

    func testKeepingOffTheRouteFindsANewWay() {
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test").withDetectedTurns()
        var guide = RouteGuide(route: route, network: ladder(for: route))
        var time = 0.0
        var cues = run(&guide, through: [(0, 0), (0, 200)], from: &time)
        // The path ahead is too muddy: the runner takes the rung east and goes on up the other street.
        cues = run(&guide, through: [(0, 200), (200, 200), (200, 400)], from: &time)
        XCTAssertEqual(cues.filter(isOffRoute).count, 1, "\(cues)")
        let rerouted = cues.compactMap { cue -> Int? in if case let .rerouted(meters) = cue { return meters } else { return nil } }
        XCTAssertEqual(rerouted.count, 1, "\(cues)")
        // Not straight back to the route it avoided: on north to the rung at 600 (or just past it), then west.
        XCTAssertEqual(Double(rerouted.first ?? 0), 600, accuracy: 80)
        XCTAssertFalse(guide.status.isOffRoute)
        XCTAssertTrue(guide.route.points.contains { $0.geoPoint.distance(to: at(200, 600)) < 5 }, "turns west at the rung at 600")
        XCTAssertFalse(guide.route.points.contains { $0.geoPoint.distance(to: at(100, 400)) < 5 }, "not back at the rung at 400")
        XCTAssertEqual(guide.route.distanceMeters, 370 + 200 + 400, accuracy: 30)

        // Following the new way gives no more off-route cues and ends at the finish.
        let rest = run(&guide, through: [(200, 400), (200, 600), (0, 600), (0, 1000)], from: &time)
        XCTAssertFalse(rest.contains(where: isOffRoute), "\(rest)")
        XCTAssertTrue(rest.contains { if case .now = $0 { return true } else { return false } })
        XCTAssertEqual(rest.last, .finished)
    }

    func testWithoutPathsGuidanceGoesQuietInsteadOfNagging() {
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test").withDetectedTurns()
        var guide = RouteGuide(route: route)
        var time = 0.0
        _ = run(&guide, through: [(0, 0), (0, 200)], from: &time)
        // 15 minutes on another path, 150 m east.
        var cues: [GuidanceCue] = []
        cues += run(&guide, through: [(0, 200), (150, 200), (150, 1000), (150, 300), (150, 1000), (150, 500)], from: &time)
        XCTAssertGreaterThan(time, 900)
        XCTAssertEqual(cues.filter(isOffRoute).count, 1, "\(cues)")
        XCTAssertEqual(cues.filter { $0 == .freeRunning }.count, 1, "\(cues)")
        XCTAssertEqual(guide.status.headline, "Your own way")
        // Back on the route: guidance picks up again.
        cues = run(&guide, through: [(150, 900), (0, 900), (0, 1000)], from: &time)
        XCTAssertTrue(cues.contains(.backOnRoute), "\(cues)")
        XCTAssertEqual(cues.last, .finished)
    }

    // MARK: Sharp turns

    /// 300 m north, then a 160° turn right onto a path heading back south-south-east.
    func hairpin() -> Route {
        let back = at(0, 300).moved(meters: 300, bearing: 160)
        let north = (0.0, 300.0)
        let end = (back.longitude - origin.longitude) * 111_195 * cos(origin.latitude * .pi / 180)
        let endNorth = (back.latitude - origin.latitude) * 111_195
        return Route(name: "Hairpin", points: line([(0, 0), north, (end, endNorth)]), isLoop: false, source: "test")
    }

    func testAddsASharpTurnTheDirectionsLeftOut() {
        // Like Apple Maps: one direction where the name changes, none at the hairpin.
        let route = Route(name: "", points: hairpin().points,
                          maneuvers: [RouteManeuver(kind: .depart, pointIndex: 0), RouteManeuver(kind: .arrive, pointIndex: hairpin().points.count - 1)],
                          isLoop: false, source: "Apple Maps")
        XCTAssertTrue(route.turns.isEmpty)
        let fixed = route.withMissingTurnsAdded()
        XCTAssertEqual(fixed.turns.map(\.kind), [.sharpRight])
        XCTAssertEqual(fixed.distance(of: fixed.turns[0]), 300, accuracy: 15)
        // The guide does this by itself.
        XCTAssertEqual(RouteGuide(route: route).route.turns.map(\.kind), [.sharpRight])
    }

    func testHairpinIsNotSkippedWhenGPSDriftsToTheOtherSide() {
        let route = hairpin().withDetectedTurns()
        var guide = RouteGuide(route: route)
        var cues: [GuidanceCue] = []
        var time = 0.0
        // Up the first leg; near the bend the fixes drift 6 m east, towards the leg coming back.
        for y in stride(from: 0.0, through: 290, by: 10) {
            let drift = y > 240 ? 6.0 : 0
            cues += guide.update(with: fix(at(drift, y), time))
            time += 10.0 / 3
        }
        XCTAssertTrue(cues.contains { if case let .now(m, _) = $0 { return m.kind == .sharpRight } else { return false } }, "\(cues)")
    }

    func testThenPhraseNamesSharpTurns() {
        let m = RouteManeuver(kind: .left, pointIndex: 1)
        XCTAssertEqual(GuidanceCue.now(m, then: .sharpRight).spokenText(in: .english), "Turn left now, then sharp right.")
        XCTAssertEqual(GuidanceCue.now(m, then: .sharpRight).spokenText(in: .german), "Jetzt links abbiegen, dann scharf rechts.")
    }

    // MARK: Paths from OpenStreetMap

    func testOverpassAnswerBecomesASmallNetwork() throws {
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test")
        let query = OverpassPaths.query(around: route)
        XCTAssertTrue(query.contains("around:500,50.00000,8.00000"), query)
        XCTAssertTrue(query.contains("out skel qt;"))

        // Way 1 is a straight line of 5 nodes (3 in the middle only shape it); way 2 branches off at node 3.
        var elements: [String] = []
        for i in 0..<5 {
            let p = at(0, Double(i) * 25)
            elements.append(#"{"type":"node","id":\#(i + 1),"lat":\#(p.latitude),"lon":\#(p.longitude)}"#)
        }
        let side = at(100, 50)
        elements.append(#"{"type":"node","id":9,"lat":\#(side.latitude),"lon":\#(side.longitude)}"#)
        elements.append(#"{"type":"way","id":100,"nodes":[1,2,3,4,5]}"#)
        elements.append(#"{"type":"way","id":101,"nodes":[3,9]}"#)
        let json = #"{"version":0.6,"elements":["# + elements.joined(separator: ",") + "]}"
        let network = try OverpassPaths.parse(Data(json.utf8), for: route)
        // Nodes 2 and 4 are dropped: ends 1, 5, junction 3 and node 9 stay.
        XCTAssertEqual(network.nodeCount, 4)
        XCTAssertTrue(network.fits(route))

        let decoded = try JSONDecoder().decode(PathNetwork.self, from: JSONEncoder().encode(network))
        XCTAssertEqual(decoded.nodeCount, 4)
        let way = decoded.detour(from: at(100, 50), to: route, joinBetween: 0, and: 1000)
        XCTAssertEqual(way?.joinAlong ?? 0, 50, accuracy: 2)
        XCTAssertEqual(way?.meters ?? 0, 100, accuracy: 2)
    }

    func testOverpassErrorIsReported() {
        let route = Route(name: "North", points: line([(0, 0), (0, 1000)]), isLoop: false, source: "test")
        XCTAssertThrowsError(try OverpassPaths.parse(Data("<html>Too many requests</html>".utf8), for: route))
    }
}
