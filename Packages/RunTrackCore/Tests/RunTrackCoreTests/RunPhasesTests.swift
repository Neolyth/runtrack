import XCTest
@testable import RunTrackCore

final class RunPhasesTests: XCTestCase {
    let start = Date(timeIntervalSince1970: 1_798_600_000)

    /// Like a run with strides: easy kilometers, then short fast parts with slow jogs between.
    func track(easyMeters: Double = 3500, strides: Int = 6, stridePace: Double = 260, noise: Double = 0) -> [TrackPoint] {
        var paces = [Double](repeating: 480, count: Int(easyMeters / 1000 * 480))
        for _ in 0..<strides {
            paces += [Double](repeating: stridePace, count: 20)
            paces += [Double](repeating: 560, count: 60)
        }
        var meters = 0.0
        var points = [TrackPoint(timestamp: start, latitude: 50, longitude: 8, altitude: 300)]
        for (i, pace) in paces.enumerated() {
            meters += 1000 / pace
            // Downhill 20 m per km. The noise is a repeating wobble, so the test gives the same result every time.
            let wobble = noise * sin(Double(i) * 1.3)
            points.append(TrackPoint(timestamp: start.addingTimeInterval(Double(i + 1)), latitude: 50 + (meters + wobble) / 111_195, longitude: 8,
                                     altitude: 300 - meters * 0.02))
        }
        return points
    }

    func testFindsStridesWithoutSavedSteps() throws {
        let profile = TrackProfile(track: track(noise: 0.6))
        let steps = try XCTUnwrap(FastParts.find(in: profile))
        let review = try XCTUnwrap(SessionReview(steps: steps, isEstimate: true, isDetected: true))
        XCTAssertEqual(review.efforts.count, 6)
        XCTAssertEqual(review.headline, "6 fast parts found.")
        XCTAssertEqual(steps.first?.step.kind, .warmup)
        XCTAssertEqual(steps.last?.step.kind, .cooldown)
        for effort in review.efforts {
            XCTAssertEqual(effort.seconds, 20, accuracy: 6)
            XCTAssertEqual(try XCTUnwrap(effort.pace).secondsPerKilometer, 260, accuracy: 25)
        }
        XCTAssertTrue(review.notes[0].contains("per km on average"), "\(review.notes)")
        XCTAssertNil(review.nextTime)
        // A steady heart rate through strides is normal, not a sign of breaks run too hard.
        let steady = stride(from: 0.0, to: 2400, by: 5).map { HeartRateSample(timestamp: start.addingTimeInterval($0), beatsPerMinute: 155) }
        XCTAssertNil(try XCTUnwrap(SessionReview(steps: steps, heartRates: steady, isDetected: true)).nextTime)
    }

    /// The Watch counted a few meters more or less than the GPS track, so the plan alone puts the strides at the wrong moment.
    func testReplayLinesStridesUpWithTheTrack() throws {
        var plan = [WorkoutStep(id: 0, kind: .run, label: "Easy", meters: 3500)]
        for _ in 0..<6 {
            plan.append(WorkoutStep(id: plan.count, kind: .run, label: "Stride", seconds: 20))
            plan.append(WorkoutStep(id: plan.count, kind: .recover, label: "Jog", seconds: 60))
        }
        for easy in [3475.0, 3500, 3525] {
            let points = track(easyMeters: easy)
            let steps = try XCTUnwrap(SessionReplay.steps(of: plan, in: points, measuredMeters: 0), "\(easy)")
            let efforts = SessionReview.efforts(in: steps)
            XCTAssertEqual(efforts.count, 6)
            for (i, effort) in efforts.enumerated() {
                XCTAssertEqual(effort.start.timeIntervalSince(start), easy * 0.48 + Double(i) * 80, accuracy: 3, "\(easy)")
                XCTAssertEqual(try XCTUnwrap(effort.pace).secondsPerKilometer, 260, accuracy: 15, "\(easy)")
            }
        }
        // Moving the set must not make strides out of an even run.
        XCTAssertNil(SessionReplay.steps(of: plan, in: track(easyMeters: 4600, strides: 0, noise: 0.8), measuredMeters: 0))
    }

    func testAnEvenRunHasNoFastParts() {
        XCTAssertNil(FastParts.find(in: TrackProfile(track: track(strides: 0, noise: 0.8))))
        // Two quick moments, say across a road, are not a session.
        XCTAssertNil(FastParts.find(in: TrackProfile(track: track(strides: 2))))
        XCTAssertNil(FastParts.find(in: TrackProfile(track: [])))
    }

    func testPhasesLieOnTheTrack() throws {
        let profile = TrackProfile(track: track())
        let steps = try XCTUnwrap(FastParts.find(in: profile))
        let phases = try XCTUnwrap(SessionReview(steps: steps, isDetected: true)).phases(on: profile)
        XCTAssertEqual(phases.filter(\.isEffort).count, 6)
        let first = try XCTUnwrap(phases[0].range)
        XCTAssertEqual(first.upperBound, 3500, accuracy: 20)
        XCTAssertEqual(try XCTUnwrap(phases[0].elevationChange), -70, accuracy: 3)
        // Each part starts where the one before it ends.
        for (a, b) in zip(phases, phases.dropFirst()) {
            XCTAssertEqual(try XCTUnwrap(a.range).upperBound, try XCTUnwrap(b.range).lowerBound, accuracy: 0.01)
        }
        XCTAssertNil(try XCTUnwrap(SessionReview(steps: steps)).phases(on: nil)[0].range)
    }

    func testPaceSamplesShowTheStrides() {
        let samples = TrackProfile(track: track()).paceSamples()
        XCTAssertEqual(samples.count, 240)
        XCTAssertEqual(samples[60].secondsPerKilometer, 480, accuracy: 5)
        var peaks = 0
        for (a, b) in zip(samples, samples.dropFirst()) where a.secondsPerKilometer >= 330 && b.secondsPerKilometer < 330 { peaks += 1 }
        XCTAssertEqual(peaks, 6)
        XCTAssertTrue(TrackProfile(track: []).paceSamples().isEmpty)
    }

    func testKilometersWithHeightHeartRateAndTheRest() {
        let points = track()
        let beats = stride(from: 0.0, to: 2200, by: 5).map { HeartRateSample(timestamp: start.addingTimeInterval($0), beatsPerMinute: 140 + $0 / 100) }
        let splits = TrackProfile(track: points).kilometerSplits(heartRates: beats)
        XCTAssertEqual(splits.count, 5)
        XCTAssertEqual(splits[0].seconds, 480, accuracy: 1)
        XCTAssertEqual(splits[1].elevationChange, -20, accuracy: 0.5)
        XCTAssertEqual(splits[0].averageHeartRate ?? 0, 142.4, accuracy: 0.2)
        XCTAssertTrue(splits[3].isWhole)
        XCTAssertFalse(splits[4].isWhole)
        XCTAssertLessThan(splits[4].meters, 1000)
    }

    func testStridesThatFadeGetATip() throws {
        let steps = (1...6).flatMap { rep -> [RecordedStep] in
            let at = start.addingTimeInterval(Double(rep) * 80)
            let position = SessionOutline.Position(block: 0, rep: rep, repeats: 6, step: 0)
            return [RecordedStep(step: WorkoutStep(id: rep, kind: .run, label: "Stride", seconds: 20, pace: PaceRange(around: 240)), position: position,
                                 seconds: 20, meters: rep <= 3 ? 90 : 72, completed: true, start: at, end: at.addingTimeInterval(20))]
        }
        let review = try XCTUnwrap(SessionReview(steps: steps))
        XCTAssertEqual(review.headline, "6 of 6 repeats done.")
        XCTAssertTrue(review.notes.contains("The later ones were slower."), "\(review.notes)")
        XCTAssertTrue(review.nextTime?.hasPrefix("Take a longer break") ?? false)
    }
}
