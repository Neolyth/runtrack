import XCTest
@testable import RunTrackCore

final class FuelingTests: XCTestCase {
    func testShortRunsNeedNoFuel() {
        XCTAssertFalse(FuelPlan(expectedSeconds: 35 * 60).needsFuel)
        XCTAssertFalse(FuelPlan(expectedSeconds: 59 * 60).needsFuel)
        XCTAssertNil(FuelPlan(expectedSeconds: 45 * 60).summary)
    }

    func testAnHourIsOptionalLongerIsRecommended() {
        let hour = FuelPlan(expectedSeconds: 65 * 60)
        XCTAssertEqual(hour.times, [40])
        XCTAssertTrue(hour.isOptional)

        let long = FuelPlan(expectedSeconds: 110 * 60)
        XCTAssertEqual(long.times, [40, 70])
        XCTAssertFalse(long.isOptional)
        XCTAssertEqual(long.summary, "Take 2 gels (or your drink mix) and water. Have one at 40 and 70 minutes.")
        XCTAssertEqual(long.shortText, "2 gels · 40, 70 min")

        // Half marathon in about 2:15: 40, 70, 100 (130 would be too close to the end).
        XCTAssertEqual(FuelPlan(expectedSeconds: 135 * 60).times, [40, 70, 100])
    }

    func testSessionLengthFromSteps() {
        let long = PlannedSession(date: Date(), kind: .long, title: "Long run", summary: "", purpose: "", distanceKm: 14,
                                  steps: [WorkoutStep(id: 0, kind: .run, label: "Long", meters: 14000, pace: PaceRange(fast: 360, slow: 400))])
        XCTAssertEqual(FuelPlan.expectedSeconds(long), 14 * 380, accuracy: 1)
        XCTAssertEqual(FuelPlan(session: long).times, [40, 70])
        // No steps: the distance at an easy jog.
        let bare = PlannedSession(date: Date(), kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 5, steps: [])
        XCTAssertEqual(FuelPlan.expectedSeconds(bare), 2000, accuracy: 1)
    }

    func testCoachRemindsOnALongRun() {
        let long = PlannedSession(date: Date(), kind: .long, title: "Long run", summary: "", purpose: "", distanceKm: 14,
                                  steps: [WorkoutStep(id: 0, kind: .run, label: "Long", meters: 14000, pace: PaceRange(fast: 360, slow: 400))])
        let (said, count) = run(long, seconds: 14 * 380)
        XCTAssertEqual(count, 2)
        XCTAssertTrue(said.contains { $0.hasPrefix("Time to fuel") && $0.contains("Next one in 30 minutes") }, "\(said)")
        XCTAssertTrue(said.contains("Time to fuel: take your gel or a few gulps of your drink, with some water."), "\(said)")
    }

    func testNoReminderOnAShortRunOrWhenOff() {
        let easy = PlannedSession(date: Date(), kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 6,
                                  steps: [WorkoutStep(id: 0, kind: .run, label: "Easy", meters: 6000, pace: PaceRange(fast: 360, slow: 400))])
        XCTAssertEqual(run(easy, seconds: 6 * 380).count, 0)

        let long = PlannedSession(date: Date(), kind: .long, title: "Long run", summary: "", purpose: "", distanceKm: 14,
                                  steps: [WorkoutStep(id: 0, kind: .run, label: "Long", meters: 14000, pace: PaceRange(fast: 360, slow: 400))])
        XCTAssertEqual(run(long, seconds: 14 * 380, options: LiveCoach.Options(fuel: false)).count, 0)
    }

    func testFreeRunRemindsAt45MinutesThenEvery30() {
        let (said, count) = run(nil, seconds: 80 * 60)
        XCTAssertEqual(count, 2)
        XCTAssertTrue(said.contains { $0.hasPrefix("45 minutes. If you're going past an hour") }, "\(said)")
        XCTAssertEqual(run(nil, seconds: 44 * 60).count, 0)
    }

    func testOldSavedOptionsTurnFuelOn() throws {
        let old = Data(#"{"steps":true,"pace":false,"heartRate":true,"splits":false}"#.utf8)
        let options = try JSONDecoder().decode(LiveCoach.Options.self, from: old)
        XCTAssertFalse(options.pace)
        XCTAssertFalse(options.splits)
        XCTAssertTrue(options.fuel)
    }

    /// Runs at 6:20 /km for `seconds`, and returns what the coach said and how many fuel reminders it gave.
    private func run(_ session: PlannedSession?, seconds: Int, options: LiveCoach.Options = LiveCoach.Options()) -> (said: [String], count: Int) {
        var guide = session.map { SessionGuide(steps: $0.steps) }
        var coach = LiveCoach(session: session, maxHeartRate: nil, options: options)
        var said = coach.start(guide: guide)
        var meters = 0.0
        for t in 1...seconds {
            meters += 1000 / 380.0
            let changed = guide?.update(elapsed: Double(t), meters: meters) ?? false
            said += coach.update(elapsed: Double(t), meters: meters, heartRate: nil, guide: guide, stepChanged: changed)
        }
        return (said, coach.fuelCues)
    }
}
