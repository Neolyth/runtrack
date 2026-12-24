import XCTest
@testable import RunTrackCore

final class SessionReviewTests: XCTestCase {
    let easy = PaceRange(fast: 340, slow: 380)
    let target = PaceRange(fast: 290, slow: 300)
    let start = Date(timeIntervalSince1970: 1_796_800_000)

    func session(reps: Int = 6, meters: Double = 800) -> [WorkoutStep] {
        SessionBuilder.expand([
            StepBlock(steps: [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 2000, pace: easy)]),
            StepBlock(repeats: reps, steps: [
                WorkoutStep(id: 0, kind: .run, label: "Fast", meters: meters, pace: target),
                WorkoutStep(id: 0, kind: .recover, label: "Jog", seconds: 90),
            ]),
            StepBlock(steps: [WorkoutStep(id: 0, kind: .cooldown, label: "Cool down", meters: 1500, pace: easy)]),
        ])
    }

    /// Runs the session second by second, each repeat at its own pace. Stops after `stopAfter` steps.
    func run(_ steps: [WorkoutStep], paces: [Double], warmup: Double = 360, stopAfter: Int = .max) -> SessionGuide {
        var guide = SessionGuide(steps: steps)
        var meters = 0.0, t = 0.0
        while let step = guide.current, guide.recorded.count < stopAfter, t < 9000 {
            let pace: Double
            switch step.kind {
            case .run: pace = paces[(guide.outline.positions[guide.index].rep - 1) % paces.count]
            case .recover: pace = 450
            default: pace = warmup
            }
            t += 1
            meters += 1000 / pace
            guide.update(elapsed: t, meters: meters, at: start.addingTimeInterval(t))
        }
        return guide
    }

    func testOutlineCoversEveryStep() {
        let steps = session()
        let outline = SessionOutline(steps: steps)
        XCTAssertEqual(outline.blocks.map(\.repeats), [1, 6, 1])
        XCTAssertEqual(outline.positions.count, steps.count)
        XCTAssertEqual(outline.positions[3], .init(block: 1, rep: 2, repeats: 6, step: 0))
        XCTAssertEqual(outline.positions.last?.block, 2)
        XCTAssertEqual(outline.label(at: 3), "Fast")
    }

    func testStridesAndGermanPlansGroupWithoutNumbers() {
        var steps = [WorkoutStep(id: 0, kind: .run, label: "Easy", meters: 5000, pace: easy)]
        for rep in 1...6 {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: "Stride \(rep) of 6", seconds: 20, pace: target))
            steps.append(WorkoutStep(id: steps.count, kind: .recover, label: "Walk or jog", seconds: 60))
        }
        let outline = SessionOutline(steps: steps)
        XCTAssertEqual(outline.blocks.map(\.repeats), [1, 6])
        XCTAssertEqual(outline.blocks[1].steps[0].label, "Stride")
        XCTAssertEqual(outline.positions.count, steps.count)
        XCTAssertEqual(SessionBuilder.baseLabel("Wdh. 2 von 6"), "Fast")
        XCTAssertEqual(SessionBuilder.baseLabel("Steigerung 2 von 6"), "Steigerung")
        // Too short to judge the pace, so it only counts them.
        let review = SessionReview(steps: run(steps, paces: [240]).recorded)
        XCTAssertEqual(review?.headline, "6 of 6 repeats done.")
        XCTAssertNil(review?.nextTime)
    }

    func testGuideKnowsTheRepeat() {
        let guide = run(session(), paces: [295], stopAfter: 4)
        XCTAssertEqual(guide.recorded.count, 4)
        XCTAssertEqual(guide.repeatPosition?.rep, 2)
        XCTAssertEqual(guide.repeatPosition?.repeats, 6)
        XCTAssertEqual(guide.currentLabel, "Jog")
        XCTAssertEqual(guide.nextLabel, "Fast")
        XCTAssertEqual(guide.lastEffort?.verdict, .onPace)
    }

    func testEvenSessionIsPraised() throws {
        let review = try XCTUnwrap(SessionReview(steps: run(session(), paces: [295]).recorded))
        XCTAssertEqual(review.efforts.count, 6)
        XCTAssertEqual(review.headline, "All 6 on pace.")
        XCTAssertTrue(review.notes[0].hasPrefix("Very even"), "\(review.notes)")
        XCTAssertEqual(review.nextTime, "Well paced. Run it the same way next time.")
    }

    func testFadingAndTooFastAndUneven() throws {
        let fade = try XCTUnwrap(SessionReview(steps: run(session(), paces: [275, 280, 292, 298, 310, 318]).recorded))
        XCTAssertEqual(fade.headline, "2 of 6 on pace.")
        XCTAssertTrue(fade.notes[0].hasPrefix("You slowed down along the way: 4:3"), "\(fade.notes)")
        XCTAssertTrue(fade.nextTime?.hasPrefix("Run the first repeat at about 5:00") ?? false)

        let fast = try XCTUnwrap(SessionReview(steps: run(session(), paces: [270]).recorded))
        XCTAssertEqual(fast.headline, "0 of 6 on pace.")
        XCTAssertTrue(fast.notes.contains { $0.contains("faster than the 4:50–5:00 target") }, "\(fast.notes)")
        XCTAssertTrue(fast.nextTime?.hasPrefix("Hold back") ?? false)

        let uneven = try XCTUnwrap(SessionReview(steps: run(session(), paces: [278, 305, 280, 304, 279, 306]).recorded))
        XCTAssertTrue(uneven.notes.contains { $0.hasPrefix("A bit uneven") }, "\(uneven.notes)")
    }

    func testStoppingEarly() throws {
        var guide = run(session(), paces: [295], stopAfter: 7) // warm up and three repeats with their jogs
        let end = guide.stepStartSeconds
        guide.closeOut(elapsed: end + 60, meters: guide.stepStartMeters + 200, at: start.addingTimeInterval(end + 60))
        guide.closeOut(elapsed: end + 90, meters: guide.stepStartMeters + 300)
        XCTAssertEqual(guide.recorded.count, 8)
        XCTAssertEqual(guide.recorded.last?.completed, false)
        let review = try XCTUnwrap(SessionReview(steps: guide.recorded))
        XCTAssertTrue(review.notes.contains("You finished 3 of 6 repeats."), "\(review.notes)")
    }

    func testHeartRateThatStaysHighInTheBreaks() throws {
        let steps = run(session(), paces: [295]).recorded
        let end = try XCTUnwrap(steps.last?.end)
        let flat = stride(from: 0, through: end.timeIntervalSince(start), by: 5).map { HeartRateSample(timestamp: start.addingTimeInterval($0), beatsPerMinute: 170) }
        let review = try XCTUnwrap(SessionReview(steps: steps, heartRates: flat))
        XCTAssertEqual(review.efforts[0].averageHeartRate, 170)
        XCTAssertTrue(review.notes.contains { $0.contains("dropped only 0 beats") }, "\(review.notes)")
        // With a real drop there is nothing to say.
        let falling = flat.map { sample in
            let resting = steps.contains { $0.step.kind == .recover && sample.timestamp > $0.start.addingTimeInterval(20) && sample.timestamp <= $0.end }
            return HeartRateSample(timestamp: sample.timestamp, beatsPerMinute: resting ? 135 : 170)
        }
        XCTAssertFalse(try XCTUnwrap(SessionReview(steps: steps, heartRates: falling)).notes.contains { $0.contains("dropped only") })
    }

    func testRecordedStepSurvivesSaving() throws {
        let step = run(session(), paces: [295]).recorded[1]
        XCTAssertEqual(RecordedStep.decode(try XCTUnwrap(step.encoded)), step)
        XCTAssertNil(RecordedStep.decode("{}"))
    }

    // MARK: Older runs, from the GPS track

    /// A straight track along a meridian, one fix a second, run at the paces the session asks for.
    func track(paces: [Double], skipWarmup: Bool = false) -> (points: [TrackPoint], meters: Double) {
        var guide = SessionGuide(steps: session())
        if skipWarmup { guide.advance(elapsed: 0, meters: 0) }
        var meters = 0.0, t = 0.0
        var points = [TrackPoint(timestamp: start, latitude: 50, longitude: 8)]
        while let step = guide.current {
            t += 1
            meters += 1000 / (step.kind == .run ? paces[(guide.outline.positions[guide.index].rep - 1) % paces.count] : (step.kind == .recover ? 450 : 360))
            points.append(TrackPoint(timestamp: start.addingTimeInterval(t), latitude: 50 + meters / 111_195, longitude: 8))
            guide.update(elapsed: t, meters: meters)
        }
        return (points, meters)
    }

    func testReplayFindsTheRepeats() throws {
        let run = track(paces: [295])
        let steps = try XCTUnwrap(SessionReplay.steps(of: session(), in: run.points, measuredMeters: run.meters))
        let review = try XCTUnwrap(SessionReview(steps: steps, isEstimate: true))
        XCTAssertEqual(review.efforts.count, 6)
        XCTAssertEqual(review.headline, "All 6 on pace.")
        XCTAssertTrue(review.isEstimate)
    }

    func testReplayRefusesARunThatDoesNotFit() {
        // An even run without any fast parts, and one whose distance does not match.
        let even = (0...3600).map { TrackPoint(timestamp: start.addingTimeInterval(Double($0)), latitude: 50 + Double($0) * 2.8 / 111_195, longitude: 8) }
        XCTAssertNil(SessionReplay.steps(of: session(), in: even, measuredMeters: 10_080))
        let run = track(paces: [295])
        XCTAssertNil(SessionReplay.steps(of: session(), in: run.points, measuredMeters: run.meters * 1.5))
        XCTAssertNil(SessionReplay.steps(of: session(), in: [], measuredMeters: 1000))
        // Warm up skipped: the steps no longer line up with the fast parts.
        let skipped = track(paces: [295], skipWarmup: true)
        XCTAssertNil(SessionReplay.steps(of: session(), in: skipped.points, measuredMeters: skipped.meters))
    }

    func testCoachHearsEachRepeat() throws {
        let review = try XCTUnwrap(SessionReview(steps: run(session(), paces: [295]).recorded))
        XCTAssertTrue(review.coachText.contains("Fast [2/6] 80"), review.coachText)
        let summary = RunSummary(id: UUID(), startDate: start, duration: 3000, distanceMeters: 8300)
        let request = Coach.runFeedbackRequest(run: summary, session: nil, changes: [], review: review)
        XCTAssertTrue(request.contains("The parts as I ran them: Warm up 2000 m") || request.contains("The parts as I ran them: Warm up 200"), request)
    }

    func testVoiceAfterARepeat() {
        let done = run(session(), paces: [295], stopAfter: 2).recorded
        XCTAssertEqual(LiveCoach.repeatFeedback(done[1]), "4 minutes 55 per kilometer, right on pace.")
        XCTAssertNil(LiveCoach.repeatFeedback(done[0]))
    }
}
