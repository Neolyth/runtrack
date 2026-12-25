import XCTest
@testable import RunTrackCore

/// Road, woods and fields along a route, and loops that head for what the runner wants.
final class GroundTests: XCTestCase {
    let origin = GeoPoint(latitude: 50, longitude: 8)

    func at(_ east: Double, _ north: Double) -> GeoPoint {
        origin.moved(meters: north, bearing: 0).moved(meters: east, bearing: 90)
    }

    func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [GeoPoint] {
        [at(x0, y0), at(x1, y0), at(x1, y1), at(x0, y1), at(x0, y0)]
    }

    func route(_ corners: [GeoPoint]) -> Route {
        Route(name: "", points: corners.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }, isLoop: false, source: "test")
    }

    func json(_ line: [GeoPoint]) -> String {
        "[" + line.map { #"{"lat":\#($0.latitude),"lon":\#($0.longitude)}"# }.joined(separator: ",") + "]"
    }

    /// 1 km north: 250 m of street, 250 m of path in town, 250 m of woods, 250 m of fields.
    func testMixFromAnOverpassAnswer() throws {
        let elements = [
            #"{"type":"way","id":1,"tags":{"highway":"residential"},"geometry":\#(json([at(4, -50), at(4, 250)]))}"#,
            // A street that only crosses the path does not count.
            #"{"type":"way","id":2,"tags":{"highway":"primary"},"geometry":\#(json([at(-300, 400), at(300, 400)]))}"#,
            #"{"type":"way","id":3,"tags":{"highway":"track"},"geometry":\#(json([at(-3, 250), at(-3, 1050)]))}"#,
            // The wood's outline comes in two pieces, as in a relation.
            #"{"type":"relation","id":4,"tags":{"landuse":"forest","type":"multipolygon"},"members":[{"type":"way","ref":1,"role":"outer","geometry":\#(json([at(-200, 500), at(200, 500), at(200, 750)]))},{"type":"way","ref":2,"role":"outer","geometry":\#(json([at(200, 750), at(-200, 750), at(-200, 500)]))},{"type":"node","ref":9,"role":""}]}"#,
            #"{"type":"way","id":5,"tags":{"landuse":"farmland"},"geometry":\#(json(box(-200, 750, 200, 1100)))}"#,
        ]
        let map = try OverpassGround.parse(Data(#"{"elements":[\#(elements.joined(separator: ","))]}"#.utf8), origin: origin)
        let mix = try XCTUnwrap(map.mix(of: route([origin, at(0, 1000)])))
        XCTAssertEqual(mix.road, 0.25, accuracy: 0.03)
        XCTAssertEqual(mix.other, 0.25, accuracy: 0.03)
        XCTAssertEqual(mix.woods, 0.25, accuracy: 0.03)
        XCTAssertEqual(mix.fields, 0.25, accuracy: 0.03)
    }

    func testClearingAndWoodInsideAField() {
        var map = GroundMap(origin: origin)
        map.addArea(.fields, rings: [box(-1000, -1000, 1000, 1000)])
        map.addArea(.woods, rings: [box(-300, -300, 300, 300), box(-100, -100, 100, 100)])
        XCTAssertEqual(map.cover(at: at(200, 0)), .woods)
        XCTAssertEqual(map.cover(at: origin), .fields)
        XCTAssertEqual(map.cover(at: at(2000, 0)), .other)
    }

    func testNoMixWithoutStreets() {
        XCTAssertNil(GroundMap(origin: origin).mix(of: route([origin, at(0, 1000)])))
    }

    func testCutOffAnswerIsAnError() {
        let data = Data(#"{"elements":[],"remark":"runtime error: Query timed out"}"#.utf8)
        XCTAssertThrowsError(try OverpassGround.parse(data, origin: origin))
        XCTAssertThrowsError(try OverpassGround.parse(Data("<html>busy</html>".utf8), origin: origin))
    }

    func testPercentagesAddUpTo100() {
        let mix = GroundMix(road: 1.0 / 3, woods: 1.0 / 3, fields: 1.0 / 3)
        XCTAssertEqual(mix.percentages.map(\.percent).reduce(0, +), 100)
        XCTAssertEqual(mix.percentages.last?.percent, 0)
    }

    func testWish() {
        let wish = GroundWish(road: .little, woods: .mostly)
        XCTAssertTrue(wish.isMet(by: GroundMix(road: 0.1, woods: 0.8, other: 0.1)))
        XCTAssertFalse(wish.isMet(by: GroundMix(road: 0.9, woods: 0.1)))
        XCTAssertTrue(GroundWish.any.isMet(by: GroundMix(road: 1)))
    }

    func testRankingPrefersTheWantedGround() {
        var road = route([origin, at(0, 5000)]), woods = route([origin, at(0, 5100)])
        road.ground = GroundMix(road: 1)
        woods.ground = GroundMix(road: 0.1, woods: 0.9)
        var request = RouteRequest(start: origin, distanceMeters: 5000)
        XCTAssertEqual(RouteRanking.ranked([woods, road], for: request).first?.id, road.id)
        request.ground.woods = .mostly
        XCTAssertEqual(RouteRanking.ranked([road, woods], for: request).first?.id, woods.id)
    }

    func testLoopsHeadForTheWoods() {
        var map = GroundMap(origin: origin)
        // Woods to the east, town elsewhere.
        map.addArea(.woods, rings: [box(200, -3000, 4000, 3000)])
        let loops = map.loops(from: origin, meters: 8000, wish: GroundWish(woods: .mostly), count: 3)
        XCTAssertEqual(loops.count, 3)
        XCTAssertEqual(abs(Angle.difference(from: 90, to: loops[0].bearing)), 0, accuracy: 60)
        XCTAssertTrue(loops[0].waypoints.allSatisfy { map.cover(at: $0) == .woods })
        // And away from them when only a little is wanted.
        let away = map.loops(from: origin, meters: 8000, wish: GroundWish(woods: .little), count: 1)
        XCTAssertEqual(abs(Angle.difference(from: 270, to: away[0].bearing)), 0, accuracy: 60)
        // The same loop at half the size.
        let half = loops[0].scaled(by: 0.5, from: origin)
        XCTAssertEqual(origin.distance(to: half.waypoints[1]), origin.distance(to: loops[0].waypoints[1]) / 2, accuracy: 5)
    }

    func testQueries() {
        let along = OverpassGround.query(along: [route([origin, at(0, 1000)])])
        XCTAssertTrue(along.contains(#"way["highway"](around:"#), along)
        // Without the full form for relations, big woods come back without an outline.
        XCTAssertTrue(along.contains("rel.all;\nout geom qt;"), along)
        XCTAssertTrue(along.contains("is_in(50.00000,8.00000)->.here;"), along)
        let area = OverpassGround.query(around: origin, radius: 3000)
        XCTAssertTrue(area.contains(#"rel["type"="multipolygon"]["landuse"="forest"](49.97302,"#), area)
    }

    func testOldSavedRoutesStillOpen() throws {
        var saved = route([origin, at(0, 1000)])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("ground"))
        XCTAssertNil(try JSONDecoder().decode(Route.self, from: JSONEncoder().encode(saved)).ground)
        saved.ground = GroundMix(road: 0.5, woods: 0.5)
        XCTAssertEqual(try JSONDecoder().decode(Route.self, from: JSONEncoder().encode(saved)).ground, saved.ground)
    }
}
