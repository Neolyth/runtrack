import XCTest
@testable import RunTrackCore

/// Adding places to a chosen loop bends it and keeps the rest.
final class RouteBendTests: XCTestCase {
    let origin = GeoPoint(latitude: 47.65, longitude: 7.82)

    func at(_ east: Double, _ north: Double) -> GeoPoint {
        origin.moved(meters: north, bearing: 0).moved(meters: east, bearing: 90)
    }

    func place(_ p: GeoPoint) -> (x: Double, y: Double) {
        let xy = LocalPlane.project(p, origin: origin)
        return (xy.x, xy.y)
    }

    /// Hills in the south, a flat valley in the north.
    func height(_ y: Double) -> Double { 370 + max(0, -y - 800) * 0.1 }

    func route(_ corners: [(x: Double, y: Double)], isLoop: Bool) -> Route {
        var points: [RoutePoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 20))
            for i in (points.isEmpty ? 0 : 1)...n {
                let f = Double(i) / Double(n)
                let y = a.y + (b.y - a.y) * f
                let p = at(a.x + (b.x - a.x) * f, y)
                points.append(RoutePoint(latitude: p.latitude, longitude: p.longitude, elevation: height(y)))
            }
        }
        return Route(name: "Loop", points: points, isLoop: isLoop, source: "test").withDetectedTurns()
    }

    /// 7.6 km from a start in the north: east side, over the hills in the south, back up the west side.
    var loop: Route { route([(0, 0), (800, 0), (800, -2000), (-1000, -2000), (-1000, 0), (0, 0)], isLoop: true) }

    /// Streets every 200 m, each leg along one street and then another.
    var streets: RouteBend.Directions {
        { [self] points in
            var corners: [(x: Double, y: Double)] = []
            for (a, b) in zip(points.map(place), points.map(place).dropFirst()) {
                let snap = { (p: (x: Double, y: Double)) in (x: (p.x / 200).rounded() * 200, y: (p.y / 200).rounded() * 200) }
                let from = snap(a), to = snap(b)
                corners += [from, (x: to.x, y: from.y), to]
            }
            return route(corners, isLoop: false)
        }
    }

    /// Charles's case: two places a little west of a hilly loop, tapped against the running direction.
    func testTwoPlacesBesideTheLoopKeepLengthHillsAndShape() async throws {
        let stops = [at(-1600, -200), at(-1600, -600)]
        let bent = try await RouteBend.bend(loop, through: stops, directions: streets)
        for stop in stops { XCTAssertLessThan(RouteBend.nearest(to: stop, on: bent).distance, RouteBend.passes) }
        XCTAssertTrue(bent.isLoop)
        XCTAssertEqual(bent.distanceMeters, loop.distanceMeters, accuracy: loop.distanceMeters * 0.2)
        XCTAssertEqual(bent.ascentMeters, loop.ascentMeters, accuracy: 15)
        XCTAssertLessThan(RouteBend.retracedMeters(bent), 100)
        // The far side is untouched, and it is a new route to save.
        for far in [at(800, -1000), at(0, -2000)] { XCTAssertLessThan(RouteBend.nearest(to: far, on: bent).distance, 5) }
        XCTAssertNotEqual(bent.id, loop.id)
        XCTAssertNotEqual(bent.name, "Loop")
        XCTAssertEqual(bent.maneuvers.filter { !$0.kind.isTurn }.count, 2)
    }

    func testPlacesOnOppositeSides() async throws {
        let stops = [at(-1400, -1000), at(1200, -1000)]
        XCTAssertEqual(RouteBend.groups(of: stops, along: loop).count, 2)
        let bent = try await RouteBend.bend(loop, through: stops, directions: streets)
        for stop in stops { XCTAssertLessThan(RouteBend.nearest(to: stop, on: bent).distance, RouteBend.passes) }
        XCTAssertLessThan(RouteBend.retracedMeters(bent), 100)
    }

    func testAPlaceAddedLaterKeepsTheEarlierOne() async throws {
        let first = at(-1600, -600), second = at(-1600, -1200)
        let once = try await RouteBend.bend(loop, through: [first], directions: streets)
        let twice = try await RouteBend.bend(once, through: [second], keeping: [first], directions: streets)
        for stop in [first, second] { XCTAssertLessThan(RouteBend.nearest(to: stop, on: twice).distance, RouteBend.passes) }
    }

    func testAPlaceOnTheRouteChangesNothing() async throws {
        let same = loop
        let bent = try await RouteBend.bend(same, through: [at(820, -900)]) { _ in XCTFail("no directions needed"); throw URLError(.unknown) }
        XCTAssertEqual(bent, same)
    }

    func testFailedDirectionsAreReported() async {
        do {
            _ = try await RouteBend.bend(loop, through: [at(-1600, -600)]) { _ in throw URLError(.notConnectedToInternet) }
            XCTFail("should throw")
        } catch { XCTAssertTrue(error is URLError) }
    }

    func testOutAndBackIsMeasured() {
        let there = route([(0, 0), (1000, 0), (0, 0)], isLoop: true)
        XCTAssertEqual(RouteBend.retracedMeters(there), 1000, accuracy: 60)
        XCTAssertLessThan(RouteBend.retracedMeters(loop), 30)
    }

    func testDeadEndStaysOnlyForAPlaceAtItsEnd() {
        let dead = route([(0, 0), (800, 0), (800, 400), (800, 0), (1600, 0), (1600, -1000), (0, -1000), (0, 0)], isLoop: true)
        XCTAssertEqual(dead.withoutSpurs().distanceMeters, dead.distanceMeters - 800, accuracy: 50)
        XCTAssertEqual(dead.withoutSpurs(keeping: [at(800, 400)]).distanceMeters, dead.distanceMeters, accuracy: 1)
        XCTAssertEqual(dead.withoutSpurs(keeping: [at(800, 30)]).distanceMeters, dead.distanceMeters - 800, accuracy: 50)
    }
}
