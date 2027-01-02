import XCTest
@testable import RunTrackCore

/// Turns as the runner sees them: no "right, then left" on a straight street, no word for a mere
/// bend, and the right side named at a fork.
final class TurnRefinerTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)

    /// A point `east` and `north` meters from the origin.
    func at(_ p: (Double, Double)) -> GeoPoint {
        origin.moved(meters: p.1, bearing: 0).moved(meters: p.0, bearing: 90)
    }

    func route(_ corners: [(Double, Double)], turns: [RouteManeuver] = []) -> Route {
        let points = corners.map(at).map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
        return Route(name: "", points: points, maneuvers: turns, isLoop: false, source: "test")
    }

    /// Paths through corners; the same corner in two paths is a junction.
    func network(_ ways: [[(Double, Double)]], kinds: [WayKind]? = nil) -> PathNetwork {
        var keys: [String: Int] = [:]
        var nodes: [GeoPoint] = []
        let indices = ways.map { way in
            way.map { p -> Int in
                let key = "\(p.0),\(p.1)"
                if let i = keys[key] { return i }
                keys[key] = nodes.count
                nodes.append(at(p))
                return nodes.count - 1
            }
        }
        return PathNetwork(routeID: nil, routeMeters: 0, nodes: nodes, ways: indices, kinds: kinds)
    }

    /// A route on the left pavement that crosses to the right one half way up.
    var crossing: Route {
        route([(0, 0), (0, 300), (12, 300), (12, 600)],
              turns: [RouteManeuver(kind: .right, pointIndex: 1), RouteManeuver(kind: .left, pointIndex: 2)])
    }

    func testCrossingAStraightStreetIsNotATurn() {
        let street = network([[(0, 0), (0, 300), (0, 600)], [(12, 0), (12, 300), (12, 600)], [(0, 300), (12, 300)]])
        let once = TurnRefiner.refine(crossing, network: street)
        XCTAssertEqual(once.turns, [])
        XCTAssertEqual(TurnRefiner.refine(once, network: street).turns, [], "a second look must not bring them back")
    }

    func testDoglegWhereTheStreetEndsKeepsItsTurns() {
        // The first street ends at a house: the way on starts 12 m to the right.
        let street = network([[(0, 0), (0, 300)], [(12, 300), (12, 600)], [(0, 300), (12, 300), (200, 300)]])
        XCTAssertEqual(TurnRefiner.refine(crossing, network: street).turns.map(\.kind), [.right, .left])
        XCTAssertEqual(TurnRefiner.refine(crossing, network: nil).turns.map(\.kind), [.right, .left])
    }

    func testTurnWithoutABendIsDropped() {
        let straight = route([(0, 0), (0, 200), (0, 400)], turns: [RouteManeuver(kind: .left, pointIndex: 1)])
        XCTAssertEqual(TurnRefiner.refine(straight, network: nil).turns, [])
    }

    func testBendOfTheRoadIsSilentUnlessThereIsAnotherWay() {
        let bend: [(Double, Double)] = [(0, 0), (0, 300), (-200, 500)]
        XCTAssertEqual(TurnRefiner.refine(route(bend), network: network([bend])).turns, [])
        let withSideStreet = network([bend, [(0, 300), (200, 300)]])
        XCTAssertEqual(TurnRefiner.refine(route(bend), network: withSideStreet).turns.map(\.kind), [.slightLeft])
    }

    func testForkNamesTheSideNextToTheOtherWay() {
        let footpath: [(Double, Double)] = [(0, 0), (0, 300), (-115, 500)]
        let paths = network([[(0, 0), (0, 300)], [(0, 300), (-115, 500)], [(0, 300), (-17, 500)]], kinds: [.road, .footpath, .road])
        let left = TurnRefiner.refine(route(footpath), network: paths).turns
        XCTAssertEqual(left.map(\.kind), [.keepLeft])
        XCTAssertEqual(GuidanceCue.now(left[0], then: nil).spokenText(in: .german), "Jetzt an der Gabelung links halten auf den Fußweg.")
        XCTAssertEqual(GuidanceCue.now(left[0], then: nil).spokenText(in: .english), "At the fork, keep left onto the footpath now.")
    }

    func testFootpathRightOfARoadThatCurvesLeft() {
        let footpath: [(Double, Double)] = [(0, 0), (0, 300), (-100, 400)]
        let paths = network([[(0, 0), (0, 300)], [(0, 300), (-100, 400)], [(0, 300), (-150, 360)]], kinds: [.road, .footpath, .road])
        let turns = TurnRefiner.refine(route(footpath), network: paths).turns
        XCTAssertEqual(turns.map(\.kind), [.keepRight], "the footpath goes left, but right of the road")
        XCTAssertEqual(turns.first?.atFork, true)
    }

    func testPathsSavedEarlierStillLoad() throws {
        let old = #"{"routeMeters":100,"lat":[50000000,50001000],"lon":[8000000,8000000],"ways":[[0,1]]}"#
        let network = try JSONDecoder().decode(PathNetwork.self, from: Data(old.utf8))
        XCTAssertFalse(network.isEmpty)
        XCTAssertNil(network.wayKind(ofEdge: 0))
    }

    func testPavementCountsAsTheRoad() {
        XCTAssertEqual(WayKind(tags: ["highway": "footway", "footway": "sidewalk"]), .road)
        XCTAssertEqual(WayKind(tags: ["highway": "footway"]), .footpath)
        XCTAssertEqual(WayKind(tags: ["highway": "service", "service": "driveway"]), .driveway)
    }

    // MARK: The map on the Watch

    func status(next: Double?, following: Double? = nil) -> GuidanceStatus {
        GuidanceStatus(progressMeters: 0, remainingMeters: 5000, nextTurn: nil, metersToNextTurn: next, metersToFollowingTurn: following,
                       isOffRoute: false, metersFromRoute: 0, isApproaching: false, isFinished: false)
    }

    func testMapReachesToTheNextCorner() {
        func stretch(_ s: GuidanceStatus?) -> Double { MapFraming.stretch(for: s, from: origin) }
        XCTAssertEqual(stretch(status(next: 100)), 105, accuracy: 0.1)
        XCTAssertEqual(stretch(status(next: 900)), 200, "a long straight shows 200 m")
        XCTAssertEqual(stretch(status(next: 8)), 60, "not closer than 60 m")
        XCTAssertEqual(stretch(status(next: 80, following: 110)), 115.5, accuracy: 0.1, "two quick turns are shown together")
        XCTAssertEqual(stretch(nil), 200)
    }

    func testRunnerSitsLowOnTheMapWithTheCornerInView() {
        let framing = MapFraming(runner: origin, course: 90, guidance: status(next: 150))
        // The center lies ahead of the runner, in the direction they run.
        XCTAssertEqual(origin.bearing(to: framing.center), 90, accuracy: 1)
        let ahead = origin.distance(to: framing.center)
        XCTAssertEqual(ahead / framing.heightMeters, 0.18, accuracy: 0.01)
        XCTAssertLessThan(150 - ahead, framing.heightMeters / 2, "the corner is on the map")
        XCTAssertLessThan(framing.heightMeters, 550)
    }
}
