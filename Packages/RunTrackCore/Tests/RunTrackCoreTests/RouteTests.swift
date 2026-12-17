import XCTest
@testable import RunTrackCore

final class RouteTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// An L: 500 m north, then 500 m east, one point every 10 m.
    func lRoute(withTurns: Bool = true) -> Route {
        var points: [RoutePoint] = []
        for i in 0...50 { let p = origin.moved(meters: Double(i) * 10, bearing: 0); points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude)) }
        let corner = points.last!.geoPoint
        for i in 1...50 { let p = corner.moved(meters: Double(i) * 10, bearing: 90); points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude)) }
        let route = Route(name: "L", points: points, isLoop: false, source: "test")
        return withTurns ? route.withDetectedTurns() : route
    }

    func fix(_ p: GeoPoint, _ seconds: Double) -> TrackPoint {
        TrackPoint(timestamp: t0.addingTimeInterval(seconds), latitude: p.latitude, longitude: p.longitude)
    }

    /// Runs along the route at 3 m/s, one fix every 10 m, and collects the cues.
    func run(_ guide: inout RouteGuide, along route: Route, from: Double = 0, to: Double? = nil, startTime: Double = 0) -> [GuidanceCue] {
        var cues: [GuidanceCue] = []
        var meters = from
        var time = startTime
        while meters <= (to ?? route.distanceMeters) {
            if let p = TurnDetector.point(in: route, atDistance: meters) { cues += guide.update(with: fix(p, time)) }
            meters += 10
            time += 10.0 / 3
        }
        return cues
    }

    func testDistanceAndMovedPoint() {
        let route = lRoute()
        XCTAssertEqual(route.distanceMeters, 1000, accuracy: 2)
        let p = origin.moved(meters: 1000, bearing: 90)
        XCTAssertEqual(origin.distance(to: p), 1000, accuracy: 1)
        XCTAssertEqual(origin.bearing(to: p), 90, accuracy: 0.5)
    }

    func testDetectsTheCornerAsARightTurn() {
        let route = lRoute()
        let turns = route.turns
        XCTAssertEqual(turns.count, 1)
        XCTAssertEqual(turns.first?.kind, .right)
        XCTAssertEqual(route.distance(of: turns[0]), 500, accuracy: 15)
        XCTAssertEqual(route.maneuvers.first?.kind, .depart)
        XCTAssertEqual(route.maneuvers.last?.kind, .arrive)
    }

    func testStraightRouteHasNoTurns() {
        let points = (0...100).map { i -> RoutePoint in
            let p = origin.moved(meters: Double(i) * 10, bearing: 45).moved(meters: sin(Double(i)) * 2, bearing: 135)
            return RoutePoint(latitude: p.latitude, longitude: p.longitude)
        }
        XCTAssertTrue(Route(name: "", points: points, isLoop: false, source: "").withDetectedTurns().turns.isEmpty)
    }

    func testSimplifyKeepsShapeAndTurns() {
        let route = lRoute()
        let simple = route.simplified(tolerance: 3)
        XCTAssertLessThan(simple.points.count, 6)
        XCTAssertEqual(simple.distanceMeters, route.distanceMeters, accuracy: 2)
        XCTAssertEqual(simple.distance(of: simple.turns[0]), route.distance(of: route.turns[0]), accuracy: 1)
    }

    func testFollowingTheRouteGivesTheRightCues() {
        let route = lRoute()
        var guide = RouteGuide(route: route)
        let cues = run(&guide, along: route)
        XCTAssertEqual(cues.first, .started(routeMeters: route.distanceMeters, metersToStart: nil))
        let turn = route.turns[0]
        XCTAssertTrue(cues.contains(.upcoming(turn, meters: 200, then: nil)), "\(cues)")
        XCTAssertTrue(cues.contains(.now(turn, then: nil)))
        XCTAssertEqual(cues.last, .finished)
        XCTAssertFalse(cues.contains { if case .offRoute = $0 { return true } else { return false } })
        XCTAssertTrue(guide.status.isFinished)
    }

    func testStatusCountsDownToTheTurn() {
        let route = lRoute()
        var guide = RouteGuide(route: route)
        _ = run(&guide, along: route, to: 300)
        XCTAssertEqual(guide.status.progressMeters, 300, accuracy: 5)
        XCTAssertEqual(guide.status.metersToNextTurn ?? 0, 200, accuracy: 15)
        XCTAssertEqual(guide.status.headline, "Turn right")
        XCTAssertEqual(guide.status.remainingMeters, 700, accuracy: 5)
    }

    func testOffRouteAndBack() {
        let route = lRoute()
        var guide = RouteGuide(route: route)
        _ = run(&guide, along: route, to: 200)
        // Wander 60 m to the west of the route while heading north.
        let a = origin.moved(meters: 210, bearing: 0).moved(meters: 30, bearing: 270)
        let b = origin.moved(meters: 220, bearing: 0).moved(meters: 60, bearing: 270)
        let c = origin.moved(meters: 230, bearing: 0).moved(meters: 60, bearing: 270)
        var cues = guide.update(with: fix(a, 70))
        cues += guide.update(with: fix(b, 75))
        cues += guide.update(with: fix(c, 80))
        XCTAssertEqual(cues, [.offRoute(side: .right)])
        XCTAssertTrue(guide.status.isOffRoute)
        cues = guide.update(with: fix(origin.moved(meters: 240, bearing: 0), 100))
        XCTAssertEqual(cues, [.backOnRoute])
        XCTAssertEqual(guide.status.progressMeters, 240, accuracy: 5)
    }

    func testWrongWay() {
        let route = lRoute()
        var guide = RouteGuide(route: route)
        _ = run(&guide, along: route, to: 300)
        var cues: [GuidanceCue] = []
        for (i, meters) in stride(from: 290.0, through: 200, by: -10).enumerated() {
            cues += guide.update(with: fix(origin.moved(meters: meters, bearing: 0), 200 + Double(i) * 3))
        }
        XCTAssertEqual(cues.filter { $0 == .wrongWay }.count, 1)
    }

    func testRunnerAwayFromTheStartIsToldHowFar() {
        let route = lRoute()
        var guide = RouteGuide(route: route)
        let cues = guide.update(with: fix(origin.moved(meters: 300, bearing: 180), 0))
        guard case let .started(_, metersToStart)? = cues.first else { return XCTFail() }
        XCTAssertEqual(metersToStart ?? 0, 300, accuracy: 2)
        XCTAssertTrue(guide.status.isApproaching)
        XCTAssertEqual(guide.status.headline, "Head to the start")
        XCTAssertTrue(cues[0].spokenText.hasSuffix("The route starts 300 meters away."))
    }

    func testLoopFinishIsNotMistakenForItsStart() {
        // A square loop of 4 x 400 m.
        var points: [RoutePoint] = []
        var p = origin
        for bearing in [0.0, 90, 180, 270] {
            for _ in 0..<40 { points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude)); p = p.moved(meters: 10, bearing: bearing) }
        }
        points.append(RoutePoint(latitude: origin.latitude, longitude: origin.longitude))
        let route = Route(name: "", points: points, isLoop: true, source: "").withDetectedTurns()
        XCTAssertEqual(route.turns.map(\.kind), [.right, .right, .right])
        var guide = RouteGuide(route: route)
        let cues = run(&guide, along: route)
        XCTAssertEqual(cues.filter { if case .now = $0 { return true } else { return false } }.count, 3)
        XCTAssertTrue(cues.contains(.kilometer(done: 1, remainingMeters: 600)) || cues.contains { if case .kilometer(1, _) = $0 { return true } else { return false } })
        XCTAssertEqual(cues.last, .finished)
    }

    func testSpokenText() {
        let left = RouteManeuver(kind: .left, pointIndex: 3, street: "Park Lane")
        XCTAssertEqual(GuidanceCue.upcoming(left, meters: 200, then: nil).spokenText, "In 200 meters, turn left onto Park Lane.")
        XCTAssertEqual(GuidanceCue.now(left, then: .right).spokenText, "Turn left onto Park Lane now, then right.")
        let roundabout = RouteManeuver(kind: .roundabout, pointIndex: 3, exitNumber: 2)
        XCTAssertEqual(GuidanceCue.now(roundabout, then: nil).spokenText, "At the roundabout, take the second exit.")
        XCTAssertEqual(GuidanceCue.kilometer(done: 3, remainingMeters: 5200).spokenText, "3 kilometers done. 5.2 kilometers to go.")
        XCTAssertEqual(GuidanceCue.offRoute(side: .left).spokenText, "You're off the route. It's to your left.")
        XCTAssertEqual(GuidanceCue.started(routeMeters: 8000, metersToStart: nil).spokenText, "Route guidance on. 8 kilometers.")
        XCTAssertNil(RouteManeuver(kind: .left, pointIndex: 0, street: "-").street)
        XCTAssertEqual(GuidanceCue.rounded(187), 200)
        XCTAssertEqual(GuidanceCue.rounded(34), 30)
    }

    func testElevationFillAndClimb() {
        let route = lRoute(withTurns: false)
        let indices = route.evenlySpacedIndices(count: 11)
        XCTAssertEqual(indices.count, 11)
        XCTAssertEqual(indices.first, 0)
        XCTAssertEqual(indices.last, route.points.count - 1)
        // Up 50 m over the first half, down 20 m over the second.
        let elevations = indices.map { i -> Double in
            let d = route.cumulativeDistances[i]
            return d <= 500 ? 100 + d / 10 : 150 - (d - 500) / 25
        }
        let hilly = route.withElevations(elevations, at: indices)
        XCTAssertEqual(hilly.ascentMeters, 50, accuracy: 3)
        XCTAssertEqual(hilly.descentMeters, 20, accuracy: 5)
        XCTAssertEqual(hilly.climbPerKilometer, 50, accuracy: 3)
        XCTAssertEqual(hilly.points[25].elevation ?? 0, 125, accuracy: 1)
        XCTAssertEqual(hilly.elevationProfile(samples: 5).count, 5)
    }

    func testLoopWaypointsMakeACircleOfTheRightSize() {
        let points = LoopShape.waypoints(start: origin, meters: 8000, bearing: 90, count: 3)
        XCTAssertEqual(points.count, 3)
        let path = [origin] + points + [origin]
        let length = zip(path, path.dropFirst()).map { $0.distance(to: $1) }.reduce(0, +)
        // Straight lines between 4 points on the circle are shorter than the circle.
        XCTAssertEqual(length * LoopShape.detourFactor, 8000 * 0.9, accuracy: 800)
        // The middle point is the far side of the circle, due east.
        XCTAssertEqual(origin.bearing(to: points[1]), 90, accuracy: 1)
    }

    func testRankingPrefersLengthAndTerrain() {
        let base = lRoute(withTurns: false)
        let indices = base.evenlySpacedIndices(count: 11)
        let flat = base.withElevations(indices.map { _ in 100 }, at: indices)
        let hilly = base.withElevations(indices.map { 100 + Double($0 % 20) * 2 }, at: indices)
        let request = RouteRequest(start: origin, distanceMeters: 1000, terrain: .hilly)
        XCTAssertEqual(RouteRanking.ranked([flat, hilly], for: request).first?.ascentMeters, hilly.ascentMeters)
        var flatRequest = request
        flatRequest.terrain = .flat
        XCTAssertEqual(RouteRanking.ranked([hilly, flat], for: flatRequest).first?.ascentMeters, 0)
    }

    func testOpenRouteServiceRoundTrip() throws {
        let request = RouteRequest(start: origin, distanceMeters: 5000, terrain: .hilly)
        let url = OpenRouteService.urlRequest(for: request, apiKey: "KEY", seed: 2)
        XCTAssertEqual(url.url?.absoluteString, "https://api.heigit.org/openrouteservice/v2/directions/foot-hiking/geojson")
        XCTAssertEqual(url.value(forHTTPHeaderField: "Authorization"), "KEY")
        let body = String(decoding: url.httpBody ?? Data(), as: UTF8.self)
        XCTAssertTrue(body.contains(#""round_trip":{"length":5000,"points":4,"seed":2}"#), body)
        XCTAssertTrue(body.contains(#""coordinates":[[8"#), body)

        let json = """
        {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"segments":[{"distance":1000,"steps":[
          {"distance":500,"type":11,"instruction":"Head north","name":"-","way_points":[0,1]},
          {"distance":500,"type":1,"instruction":"Turn right onto Park Lane","name":"Park Lane","way_points":[1,2]},
          {"distance":0,"type":10,"instruction":"Arrive","name":"-","way_points":[2,2]}]}]},
          "geometry":{"type":"LineString","coordinates":[[8.0,50.0,100.0],[8.0,50.0045,120.0],[8.007,50.0045,110.0]]}}]}
        """
        let route = try OpenRouteService.parse(Data(json.utf8), isLoop: false)
        XCTAssertEqual(route.points.count, 3)
        XCTAssertEqual(route.points[1].elevation, 120)
        XCTAssertEqual(route.maneuvers.map(\.kind), [.depart, .right, .arrive])
        XCTAssertEqual(route.turns.first?.street, "Park Lane")
        XCTAssertEqual(route.ascentMeters, 20)
        XCTAssertTrue(route.name.hasSuffix("route"))

        XCTAssertThrowsError(try OpenRouteService.parse(Data(#"{"error":{"code":2010,"message":"Could not find point"}}"#.utf8), isLoop: true))
    }

    func testElevationLookup() throws {
        let url = ElevationLookup.url(for: [origin, GeoPoint(latitude: 50.1, longitude: 8.2)])
        XCTAssertEqual(url.absoluteString, "https://api.open-meteo.com/v1/elevation?latitude=50.00000,50.10000&longitude=8.00000,8.20000")
        XCTAssertEqual(try ElevationLookup.parse(Data(#"{"elevation":[38.0,112.5]}"#.utf8)), [38, 112.5])
    }

    func testStreetFromInstruction() {
        XCTAssertEqual(InstructionText.street(from: "Turn right onto Main Street"), "Main Street")
        XCTAssertEqual(InstructionText.street(from: "Bear left on Elm Rd."), "Elm Rd")
        XCTAssertNil(InstructionText.street(from: "Turn right"))
    }

    func testRouteSurvivesEncoding() throws {
        let route = lRoute()
        let decoded = try JSONDecoder().decode(Route.self, from: JSONEncoder().encode(route))
        XCTAssertEqual(decoded, route)
        XCTAssertEqual(decoded.distanceMeters, route.distanceMeters, accuracy: 0.001)
    }
}

final class SpurTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)

    /// A path through the given (bearing, meters) legs, one point every 10 m.
    func path(_ legs: [(Double, Double)]) -> [RoutePoint] {
        var p = origin
        var points = [RoutePoint(latitude: p.latitude, longitude: p.longitude)]
        for (bearing, meters) in legs {
            for _ in 0..<Int(meters / 10) {
                p = p.moved(meters: 10, bearing: bearing)
                points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude))
            }
        }
        return points
    }

    func testRemovesADeadEndDetour() {
        // A 400 m square loop with a 150 m dead end off its second side.
        let points = path([(0, 400), (90, 200), (180, 150), (0, 150), (90, 200), (180, 400), (270, 400)])
        let route = Route(name: "", points: points, isLoop: true, source: "test").withDetectedTurns()
        XCTAssertEqual(route.distanceMeters, 1900, accuracy: 5)
        let spurs = Spurs.find(in: route)
        XCTAssertEqual(spurs.count, 1)
        let clean = route.withoutSpurs()
        XCTAssertEqual(clean.distanceMeters, 1600, accuracy: 25)
        XCTAssertEqual(clean.turns.map(\.kind), [.right, .right, .right], "\(clean.turns)")
        XCTAssertTrue(clean.isLoop)
        XCTAssertEqual(clean.maneuvers.first?.kind, .depart)
        XCTAssertEqual(clean.maneuvers.last?.kind, .arrive)
    }

    func testKeepsALollipop() {
        // Out along a lane, round a block, and back along the same lane: the lane is the only way.
        let points = path([(0, 200), (90, 300), (0, 300), (270, 300), (180, 300), (180, 200)])
        let route = Route(name: "", points: points, isLoop: true, source: "test")
        XCTAssertTrue(Spurs.find(in: route).isEmpty)
        XCTAssertEqual(route.withoutSpurs().distanceMeters, route.distanceMeters, accuracy: 0.1)
    }

    func testKeepsARouteThatIsAllOutAndBack() {
        let points = path([(0, 500), (180, 500)])
        let route = Route(name: "", points: points, isLoop: true, source: "test")
        XCTAssertEqual(route.withoutSpurs().distanceMeters, route.distanceMeters, accuracy: 0.1)
    }

    func testKeepsAPlainSquare() {
        let route = Route(name: "", points: path([(0, 400), (90, 400), (180, 400), (270, 400)]), isLoop: true, source: "test")
        XCTAssertTrue(Spurs.find(in: route).isEmpty)
    }

    func testChoosesRoutesCloseToTheWantedLength() {
        func square(_ side: Double) -> Route {
            Route(name: "", points: path([(0, side), (90, side), (180, side), (270, side)]), isLoop: true, source: "test")
        }
        let request = RouteRequest(start: origin, distanceMeters: 6500)
        let chosen = RouteRanking.choose([square(2080), square(1630), square(1550)], for: request, count: 3)
        XCTAssertEqual(chosen.count, 2)
        XCTAssertEqual(chosen.first?.distanceMeters ?? 0, 6520, accuracy: 20)
        // Nothing close: still offer the best.
        XCTAssertEqual(RouteRanking.choose([square(2500)], for: request, count: 3).count, 1)
    }

    func testGatewayErrorMessages() {
        XCTAssertThrowsError(try OpenRouteService.parse(Data(#"{"error":"Access to this API has been disallowed"}"#.utf8), isLoop: true)) {
            XCTAssertEqual($0.localizedDescription, "Access to this API has been disallowed")
        }
        XCTAssertThrowsError(try OpenRouteService.parse(Data(#"{"message":"Invalid authentication credentials"}"#.utf8), isLoop: true)) {
            XCTAssertEqual($0.localizedDescription, "Invalid authentication credentials")
        }
    }
}
