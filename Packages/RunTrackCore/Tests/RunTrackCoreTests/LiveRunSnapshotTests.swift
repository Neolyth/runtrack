import XCTest
@testable import RunTrackCore

final class LiveRunSnapshotTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testClockStartStaysPutWhileRunningAndMovesByThePause() {
        var tracker = RunTracker()
        tracker.start(at: start)
        let a = LiveRunSnapshot(tracker: tracker, guide: nil, guidance: nil, at: start.addingTimeInterval(10))
        let b = LiveRunSnapshot(tracker: tracker, guide: nil, guidance: nil, at: start.addingTimeInterval(70))
        XCTAssertEqual(a.clockStart, start)
        XCTAssertEqual(b.clockStart, start)

        tracker.pause(at: start.addingTimeInterval(100))
        let paused = LiveRunSnapshot(tracker: tracker, guide: nil, guidance: nil, at: start.addingTimeInterval(130))
        XCTAssertEqual(paused.phase, .paused)
        XCTAssertEqual(paused.elapsedSeconds, 100, accuracy: 0.001)

        tracker.resume(at: start.addingTimeInterval(160))
        let resumed = LiveRunSnapshot(tracker: tracker, guide: nil, guidance: nil, at: start.addingTimeInterval(200))
        XCTAssertEqual(resumed.phase, .running)
        XCTAssertEqual(resumed.clockStart.timeIntervalSince(start), 60, accuracy: 0.001)
    }

    func testTimedStepCountsDownOnlyWhileRunning() {
        var tracker = RunTracker()
        tracker.start(at: start)
        let guide = SessionGuide(steps: [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", seconds: 600)])
        let now = start.addingTimeInterval(60)
        let running = LiveRunSnapshot(tracker: tracker, guide: guide, guidance: nil, at: now)
        XCTAssertEqual(running.step?.endsAt?.timeIntervalSince(now) ?? 0, 540, accuracy: 0.001)
        XCTAssertEqual(running.step?.share ?? 0, 0.1, accuracy: 0.001)
        XCTAssertNil(running.step?.rep)

        tracker.pause(at: now)
        XCTAssertNil(LiveRunSnapshot(tracker: tracker, guide: guide, guidance: nil, at: now).step?.endsAt)
    }

    func testFinishedRunShowsTotalsOnly() {
        var tracker = RunTracker()
        tracker.start(at: start)
        let guide = SessionGuide(steps: [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", seconds: 600)])
        tracker.finish(at: start.addingTimeInterval(90))
        let done = LiveRunSnapshot(tracker: tracker, guide: guide, guidance: nil, at: start.addingTimeInterval(500))
        XCTAssertEqual(done.phase, .finished)
        XCTAssertEqual(done.elapsedSeconds, 90, accuracy: 0.001)
        XCTAssertNil(done.step)
    }

    func testDirectionBeatsTheStepOnlyWhenItIsClose() {
        var snapshot = LiveRunSnapshot(phase: .running, distanceMeters: 0, elapsedSeconds: 0, at: start)
        snapshot.direction = .init(headline: "Turn left", symbolName: "arrow.turn.up.left", meters: 600)
        XCTAssertNotNil(snapshot.shownDirection)
        snapshot.step = .init(label: "Fast", rep: 2, repeats: 6, share: 0.5, remaining: "200 m left")
        XCTAssertNil(snapshot.shownDirection)
        snapshot.direction?.meters = 150
        XCTAssertNotNil(snapshot.shownDirection)
        snapshot.direction?.meters = 600
        snapshot.direction?.isAwayFromRoute = true
        XCTAssertNotNil(snapshot.shownDirection)
    }

    func testUpdatesAreSpacedOutUnlessSomethingChanged() {
        let old = LiveRunSnapshot(phase: .running, distanceMeters: 1000, elapsedSeconds: 300, at: start)
        var new = old
        new.distanceMeters = 1003
        XCTAssertFalse(new.shouldReplace(old, after: 1))
        XCTAssertTrue(new.shouldReplace(old, after: 5))

        var paused = old
        paused.phase = .paused
        XCTAssertTrue(paused.shouldReplace(old, after: 0))
        XCTAssertFalse(paused.shouldReplace(paused, after: 10))
        XCTAssertTrue(paused.shouldReplace(paused, after: 60))

        var turn = old
        turn.direction = .init(headline: "Turn left", symbolName: "arrow.turn.up.left", meters: 80)
        XCTAssertTrue(turn.shouldReplace(old, after: 0))
        XCTAssertFalse(turn.shouldReplace(turn, after: 1))
        XCTAssertTrue(turn.shouldReplace(turn, after: 2))

        var rep = old
        rep.step = .init(label: "Fast", rep: 1, repeats: 6, share: 0.9, remaining: "")
        var nextRep = rep
        nextRep.step?.rep = 2
        XCTAssertTrue(nextRep.shouldReplace(rep, after: 0))
    }
}
