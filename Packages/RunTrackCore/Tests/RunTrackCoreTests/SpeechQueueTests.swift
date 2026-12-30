import XCTest
@testable import RunTrackCore

final class SpeechQueueTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func line(_ text: String, _ source: SpeechQueue.Source = .coach, at t: Double = 0, goodFor: Double = 30) -> SpeechQueue.Line {
        SpeechQueue.Line(text, source: source, added: t0.addingTimeInterval(t), goodFor: goodFor)
    }

    func testSpeaksInOrder() {
        var queue = SpeechQueue()
        queue.add([line("a"), line("b")])
        XCTAssertEqual(queue.next(at: t0).line?.text, "a")
        XCTAssertEqual(queue.next(at: t0).line?.text, "b")
        XCTAssertNil(queue.next(at: t0).line)
    }

    /// Speech was held up for five minutes: only the newest line is still worth hearing.
    func testBacklogIsNotReadOut() {
        var queue = SpeechQueue()
        queue.add([line("intro", goodFor: 90)])
        queue.add([line("pace", at: 100, goodFor: 12)])
        queue.add([line("split", at: 295)])
        let (next, expired) = queue.next(at: t0.addingTimeInterval(300))
        XCTAssertEqual(next?.text, "split")
        XCTAssertEqual(expired.map(\.text), ["intro", "pace"])
        XCTAssertTrue(queue.isEmpty)
    }

    func testNewStepReplacesCoachLinesButKeepsTurns() {
        var queue = SpeechQueue()
        queue.add([line("old step")])
        queue.add([line("turn left", .route)])
        XCTAssertEqual(queue.add([line("feedback"), line("new step")], replacing: true).map(\.text), ["old step"])
        XCTAssertEqual(queue.waiting.map(\.text), ["turn left", "feedback", "new step"])
    }

    func testPutBackComesFirstUntilItBrokeOffTwice() {
        var queue = SpeechQueue()
        queue.add([line("b")])
        var a = line("a")
        a.breaks = 1
        queue.putBack(a)
        XCTAssertEqual(queue.waiting.map(\.text), ["a", "b"])
        a = queue.next(at: t0).line!
        a.breaks += 1
        queue.putBack(a)
        XCTAssertEqual(queue.waiting.map(\.text), ["b"])
    }

    func testCountdownIsGoodForLessTimeThanAStep() {
        let session = PlannedSession(date: t0, kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 1, steps: [
            WorkoutStep(id: 0, kind: .warmup, label: "Warm-up", seconds: 60),
            WorkoutStep(id: 1, kind: .run, label: "Run", seconds: 60),
        ])
        var coach = LiveCoach(session: session, maxHeartRate: nil)
        var guide = SessionGuide(steps: session.steps)
        XCTAssertEqual(coach.start(guide: guide).count, 1)
        XCTAssertEqual(coach.cueLifetime, 90)
        var changed = guide.update(elapsed: 61, meters: 150)
        XCTAssertFalse(coach.update(elapsed: 61, meters: 150, heartRate: nil, guide: guide, stepChanged: changed).isEmpty)
        XCTAssertEqual(coach.cueLifetime, 30)
        changed = guide.update(elapsed: 113, meters: 300)
        XCTAssertFalse(coach.update(elapsed: 113, meters: 300, heartRate: nil, guide: guide, stepChanged: changed).isEmpty)
        XCTAssertEqual(coach.cueLifetime, 8)
    }
}
