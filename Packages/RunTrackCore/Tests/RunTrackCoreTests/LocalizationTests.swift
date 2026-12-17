import XCTest
@testable import RunTrackCore

final class LocalizationTests: XCTestCase {
    func testGermanSpokenDirections() {
        let left = RouteManeuver(kind: .left, pointIndex: 3, street: "Parkstraße")
        XCTAssertEqual(GuidanceCue.upcoming(left, meters: 200, then: nil).spokenText(in: .german), "In 200 Metern links abbiegen auf Parkstraße.")
        XCTAssertEqual(GuidanceCue.now(left, then: .right).spokenText(in: .german), "Jetzt links abbiegen auf Parkstraße, dann rechts.")
        let roundabout = RouteManeuver(kind: .roundabout, pointIndex: 3, exitNumber: 2)
        XCTAssertEqual(GuidanceCue.now(roundabout, then: nil).spokenText(in: .german), "Im Kreisverkehr die zweite Ausfahrt nehmen.")
        XCTAssertEqual(GuidanceCue.upcoming(roundabout, meters: 1000, then: nil).spokenText(in: .german), "In einem Kilometer im Kreisverkehr die zweite Ausfahrt nehmen.")
        XCTAssertEqual(GuidanceCue.kilometer(done: 3, remainingMeters: 5200).spokenText(in: .german), "3 Kilometer geschafft. Noch 5,2 Kilometer.")
        XCTAssertEqual(GuidanceCue.offRoute(side: .left).spokenText(in: .german), "Du bist von der Strecke abgekommen. Sie liegt links von dir.")
        XCTAssertEqual(GuidanceCue.started(routeMeters: 8000, metersToStart: 300).spokenText(in: .german), "Navigation an. 8 Kilometer. Die Strecke beginnt in 300 Metern.")
        XCTAssertEqual(GuidanceCue.finished.spokenText(in: .german), "Strecke geschafft. Stark gelaufen!")
    }

    func testEnglishStaysTheSame() {
        let left = RouteManeuver(kind: .left, pointIndex: 3, street: "Park Lane")
        XCTAssertEqual(GuidanceCue.upcoming(left, meters: 200, then: nil).spokenText(in: .english), "In 200 meters, turn left onto Park Lane.")
    }

    func testGermanRouteName() {
        let points = (0..<20).map { RoutePoint(latitude: 52.5 + Double($0) * 0.0004, longitude: 13.4) }
        let route = Route(name: "", points: points, isLoop: false, source: "")
        // No elevation: no adjective. 19 steps of about 44.5 m.
        XCTAssertEqual(RouteRanking.name(for: route, language: .german), "Strecke, 0,8 km")
        XCTAssertEqual(RouteRanking.name(for: route, language: .english), "0.8 km route")
    }

    func testFillingPlaceholders() {
        XCTAssertEqual(L10n.fill("%@ of %@ km", ["3", "5"]), "3 of 5 km")
        XCTAssertEqual(L10n.fill("%2$@ statt %1$@, etwa 80 %%", ["6 km", "8 km"]), "8 km statt 6 km, etwa 80 %")
        XCTAssertEqual(L10n.tr("Week %@: %@. On track, so the plan builds as intended.", "2", "20 of 22 km"),
                       "Week 2: 20 of 22 km. On track, so the plan builds as intended.")
    }
}
