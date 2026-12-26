import XCTest
@testable import RunTrackCore

final class SessionToolsTests: XCTestCase {
    let paces = TrainingPaces(vdot: 45, raceMeters: 21097.5, targetTime: nil)

    func intervals() -> [StepBlock] {
        [
            StepBlock(steps: [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 2000, pace: paces.easy)]),
            StepBlock(repeats: 3, steps: [
                WorkoutStep(id: 0, kind: .run, label: "Fast", meters: 1000, pace: paces.interval),
                WorkoutStep(id: 0, kind: .recover, label: "Pause", seconds: 60),
                WorkoutStep(id: 0, kind: .run, label: "Steady", meters: 2500, pace: paces.threshold),
                WorkoutStep(id: 0, kind: .recover, label: "Jog", seconds: 90),
            ]),
            StepBlock(steps: [WorkoutStep(id: 0, kind: .cooldown, label: "Cool down", meters: 1500, pace: paces.easy)]),
        ]
    }

    // MARK: Building sessions

    func testRepeatsExpandAndCompressBack() {
        let steps = SessionBuilder.expand(intervals())
        // 1 + 3 × 4 − 1 (no jog after the last rep) + 1
        XCTAssertEqual(steps.count, 13)
        XCTAssertEqual(steps.map(\.id), Array(0..<13))
        XCTAssertEqual(steps[1].label, "Fast 1/3")
        XCTAssertEqual(steps[11].label, "Steady 3/3")
        XCTAssertEqual(steps[12].kind, .cooldown)

        let blocks = SessionBuilder.blocks(from: steps)
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[1].repeats, 3)
        XCTAssertEqual(blocks[1].steps.count, 4)
        XCTAssertEqual(blocks[1].steps[0].label, "Fast")
        XCTAssertTrue(blocks[1].skipLastRecovery)
        XCTAssertEqual(SessionBuilder.expand(blocks).map(\.label), steps.map(\.label))
    }

    func testGeneratedIntervalsCompress() {
        // The plan's own intervals: warm up, 5 × 1000 m with 2:00 jogs, cool down.
        var steps = [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 2000, pace: paces.easy)]
        for rep in 1...5 {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: "Rep \(rep) of 5", meters: 1000, pace: paces.interval))
            if rep < 5 { steps.append(WorkoutStep(id: steps.count, kind: .recover, label: "Jog", seconds: 120)) }
        }
        steps.append(WorkoutStep(id: steps.count, kind: .cooldown, label: "Cool down", meters: 1500, pace: paces.easy))
        let blocks = SessionBuilder.blocks(from: steps)
        XCTAssertEqual(blocks.map(\.repeats), [1, 5, 1])
        XCTAssertEqual(SessionBuilder.expand(blocks).map(\.label), steps.map(\.label))
    }

    func testApplyUpdatesDistanceAndSummary() {
        let session = PlannedSession(date: Date(), kind: .intervals, title: "Intervals", summary: "", purpose: "", distanceKm: 8, steps: [], routeID: UUID())
        let changed = SessionBuilder.apply(intervals(), to: session, paces: paces)
        XCTAssertEqual(changed.isCustom, true)
        XCTAssertEqual(changed.routeID, session.routeID)
        // 2 + 3 × 3.5 + 1.5 km, plus about 0.2 km per jog
        XCTAssertGreaterThan(changed.distanceKm, 14)
        XCTAssertLessThan(changed.distanceKm, 16)
        XCTAssertTrue(changed.summary.hasPrefix("Warm up 2 km, 3 × (1 km at"), changed.summary)
    }

    func testCoachProposalParses() throws {
        let json = """
        {"title":"Mixed intervals","note":"Shorter reps.","blocks":[
          {"repeats":1,"steps":[{"kind":"warmup","label":"Warm up","meters":2000,"seconds":0,"zone":"easy","paceFastSeconds":0,"paceSlowSeconds":0}]},
          {"repeats":3,"steps":[{"kind":"run","label":"Fast","meters":1000,"seconds":0,"zone":"custom","paceFastSeconds":290,"paceSlowSeconds":300},
                                {"kind":"recover","label":"Pause","meters":0,"seconds":60,"zone":"none","paceFastSeconds":0,"paceSlowSeconds":0}]},
          {"repeats":1,"steps":[{"kind":"cooldown","label":"","meters":0,"seconds":0,"zone":"easy","paceFastSeconds":0,"paceSlowSeconds":0}]}
        ]}
        """
        let proposal = try Coach.parseSession(json, paces: paces)
        XCTAssertEqual(proposal.title, "Mixed intervals")
        // The cool down without a length is dropped, and so is its empty block.
        XCTAssertEqual(proposal.blocks.count, 2)
        XCTAssertEqual(proposal.blocks[1].steps[0].pace, PaceRange(fast: 290, slow: 300))
        XCTAssertNil(proposal.blocks[1].steps[1].pace)
        XCTAssertEqual(proposal.blocks[0].steps[0].pace, paces.easy)
        XCTAssertThrowsError(try Coach.parseSession(#"{"title":"","note":"","blocks":[]}"#, paces: paces))
        let session = PlannedSession(date: Date(), kind: .intervals, title: "Intervals", summary: "", purpose: "", distanceKm: 8,
                                     steps: SessionBuilder.expand(intervals()))
        let request = Coach.sessionEditRequest(session: session, paces: paces, wish: "Make it shorter")
        XCTAssertTrue(request.contains("- 3 times:"), request)
        XCTAssertTrue(request.contains("Make it shorter"))
    }

    func testRebuildKeepsCustomSessionsAndRoutes() {
        let calendar = Calendar(identifier: .iso8601)
        let today = calendar.startOfDay(for: Date())
        let day1 = today.addingTimeInterval(86_400 + 3600)
        let day2 = today.addingTimeInterval(2 * 86_400 + 3600)
        let route = UUID()
        let old = [
            PlannedSession(date: day1, kind: .intervals, title: "Mine", summary: "", purpose: "", distanceKm: 9, steps: [], isCustom: true),
            PlannedSession(date: day2, kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 6, steps: [], routeID: route),
        ]
        let fresh = [PlanWeek(number: 1, startDate: today, phase: .base, isRecoveryWeek: false, sessions: [
            PlannedSession(date: day1, kind: .threshold, title: "New", summary: "", purpose: "", distanceKm: 8, steps: []),
            PlannedSession(date: day2, kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 7, steps: []),
        ])]
        let kept = PlanGenerator.keepRunnerChoices(from: old, in: fresh, from: today, calendar: calendar)
        XCTAssertEqual(kept[0].sessions[0].title, "Mine")
        XCTAssertEqual(kept[0].sessions[1].distanceKm, 7)
        XCTAssertEqual(kept[0].sessions[1].routeID, route)
    }

    // MARK: Voice

    func guided() -> PlannedSession {
        PlannedSession(date: Date(), kind: .intervals, title: "Intervals", summary: "", purpose: "", distanceKm: 5.5,
                       steps: SessionBuilder.expand([
                           StepBlock(steps: [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 1000, pace: PaceRange(fast: 340, slow: 380))]),
                           StepBlock(repeats: 2, steps: [
                               WorkoutStep(id: 0, kind: .run, label: "Fast", meters: 1000, pace: PaceRange(fast: 290, slow: 300)),
                               WorkoutStep(id: 0, kind: .recover, label: "Jog", seconds: 60),
                           ]),
                           StepBlock(steps: [WorkoutStep(id: 0, kind: .cooldown, label: "Cool down", meters: 1000, pace: PaceRange(fast: 340, slow: 380))]),
                       ]))
    }

    /// Runs a session at the given pace per step kind, one second at a time, and collects what the coach says.
    func simulate(_ session: PlannedSession, fastPace: Double, easyPace: Double = 360, heartRate: Double = 140, maxHR: Double? = 190) -> [String] {
        var guide = SessionGuide(steps: session.steps)
        var coach = LiveCoach(session: session, maxHeartRate: maxHR)
        var said = coach.start(guide: guide)
        var meters = 0.0
        var t = 0.0
        while !guide.isFinished && t < 4000 {
            t += 1
            let pace = guide.current?.kind == .run ? fastPace : (guide.current?.kind == .recover ? 420 : easyPace)
            meters += 1000 / pace
            let changed = guide.update(elapsed: t, meters: meters)
            said += coach.update(elapsed: t, meters: meters, heartRate: heartRate, guide: guide, stepChanged: changed)
        }
        return said
    }

    func testCoachAnnouncesStepsAndCountdowns() {
        let said = simulate(guided(), fastPace: 295)
        XCTAssertTrue(said[0].hasPrefix("Today: Intervals. Warm up, 1 kilometer."), said[0])
        XCTAssertTrue(said.contains { $0.hasPrefix("Rep 1 of 2, 1 kilometer. Target pace about 4 minutes 55") }, "\(said)")
        XCTAssertTrue(said.contains("Recover, 1 minute."))
        XCTAssertTrue(said.contains("Get ready: Rep 2 of 2 in 10 seconds."), "\(said)")
        XCTAssertTrue(said.contains("100 meters to go."))
        XCTAssertEqual(said.last, "Session complete. Well done!")
        // On pace all the way: no pace warnings.
        XCTAssertFalse(said.contains { $0.contains("A bit") }, "\(said)")
    }

    func testCoachWarnsWhenTooFastAndPraisesTheFix() {
        var guide = SessionGuide(steps: guided().steps)
        var coach = LiveCoach(session: guided(), maxHeartRate: nil)
        _ = coach.start(guide: guide)
        var meters = 0.0
        var said: [String] = []
        // Warm up much too fast (5:00 instead of about 6:00).
        for t in 1...150 {
            meters += 1000 / 300.0
            let changed = guide.update(elapsed: Double(t), meters: meters)
            said += coach.update(elapsed: Double(t), meters: meters, heartRate: nil, guide: guide, stepChanged: changed)
        }
        XCTAssertTrue(said.contains { $0.hasPrefix("A bit fast: 5 minutes per kilometer. Ease off to about 6 minutes.") }, "\(said)")
        for t in 151...200 {
            meters += 1000 / 360.0
            let changed = guide.update(elapsed: Double(t), meters: meters)
            said += coach.update(elapsed: Double(t), meters: meters, heartRate: nil, guide: guide, stepChanged: changed)
        }
        XCTAssertTrue(said.contains("Good, that's the pace."), "\(said)")
    }

    func testHeartRateAndSplitsOnAnEasyRun() {
        let session = PlannedSession(date: Date(), kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 3,
                                     steps: [WorkoutStep(id: 0, kind: .run, label: "Easy", meters: 3000, pace: PaceRange(fast: 340, slow: 380))])
        let said = simulate(session, fastPace: 360, heartRate: 160, maxHR: 190)
        XCTAssertTrue(said.contains("Heart rate 160, above your easy limit of 152. Slow down a little."), "\(said)")
        XCTAssertTrue(said.contains("Kilometer 1: 6 minutes. Average 6 minutes. 2 kilometers to go."), "\(said)")
        // A bit slow on an easy day is fine.
        let slow = simulate(session, fastPace: 420, heartRate: 130)
        XCTAssertFalse(slow.contains { $0.contains("slow") || $0.contains("below the plan") }, "\(slow)")
    }

    /// Runs an easy 5 km (5:40 to 6:20 per km) and returns the pace advice with its words.
    /// `pace` gives seconds per km at a time, or nil to stand still. Distance arrives every 5 seconds, as on the Watch.
    private func easyRun(heartRate: Double? = 130, options: LiveCoach.Options = .init(), seconds: Int = 1200,
                         pace: (Int) -> Double?) -> [(t: Int, advice: LiveCoach.PaceAdvice, said: [String])] {
        let session = PlannedSession(date: Date(), kind: .easy, title: "Easy", summary: "", purpose: "", distanceKm: 5,
                                     steps: [WorkoutStep(id: 0, kind: .run, label: "Easy", meters: 5000, pace: PaceRange(fast: 340, slow: 380))])
        var guide = SessionGuide(steps: session.steps)
        var coach = LiveCoach(session: session, maxHeartRate: 190, options: options)
        var run = 0.0, meters = 0.0
        var advice: [(t: Int, advice: LiveCoach.PaceAdvice, said: [String])] = []
        for t in 1...seconds {
            if let pace = pace(t) { run += 1000 / pace }
            if t % 5 == 0 { meters = run }
            let changed = guide.update(elapsed: Double(t), meters: meters)
            let said = coach.update(elapsed: Double(t), meters: meters, heartRate: heartRate, guide: guide, stepChanged: changed)
            if let given = coach.paceAdvice { advice.append((t: t, advice: given, said: said)) }
        }
        return advice
    }

    func testFarTooSlowOnAnEasyRunIsSaid() {
        let advice = easyRun { _ in 480 }
        XCTAssertEqual(advice.first?.advice, .speedUp)
        XCTAssertTrue(advice.first?.said.first?.hasPrefix("Well below the plan: ") ?? false, "\(advice)")
        XCTAssertTrue(advice.first?.said.first?.hasSuffix("Speed up a little, to about 6 minutes 20.") ?? false, "\(advice)")
        XCTAssertLessThan(advice.first?.t ?? .max, 200)
        // Reminders stay rare, and every one has words.
        XCTAssertLessThanOrEqual(advice.count, 7)
        XCTAssertTrue(advice.allSatisfy { !$0.said.isEmpty })
    }

    func testNoPaceAdviceAfterASlowStartOrAtARoad() {
        // The step's average stays slow long after the pace is right again: no more advice.
        let slowStart = easyRun { $0 <= 240 ? 480 : 360 }
        XCTAssertTrue(slowStart.allSatisfy { $0.t <= 300 }, "\(slowStart)")
        for stop in [8, 14, 20, 30, 60] {
            let advice = easyRun { (400..<400 + stop).contains($0) ? nil : 360 }
            XCTAssertTrue(advice.isEmpty, "\(stop) s stop: \(advice)")
        }
    }

    func testFastFinishOfALongRunHoldsItsPace() {
        let session = PlannedSession(date: Date(), kind: .long, title: "Long", summary: "", purpose: "", distanceKm: 3,
                                     steps: [WorkoutStep(id: 0, kind: .run, label: "Goal pace", meters: 3000, pace: PaceRange(around: 300))])
        let onPace = simulate(session, fastPace: 300, heartRate: 165, maxHR: 190)
        XCTAssertFalse(onPace.contains { $0.contains("Heart rate") }, "\(onPace)")
        let slow = simulate(session, fastPace: 330, heartRate: 165, maxHR: 190)
        XCTAssertTrue(slow.contains { $0.hasPrefix("A bit slow: 5 minutes 30") }, "\(slow)")
    }

    func testNoCallForSpeedWhenTheHeartRateIsUpOrPaceIsOff() {
        XCTAssertTrue(easyRun(heartRate: 160) { _ in 480 }.isEmpty)
        XCTAssertTrue(easyRun(heartRate: 149) { _ in 480 }.isEmpty)
        XCTAssertTrue(easyRun(options: .init(pace: false)) { _ in 480 }.isEmpty)
        XCTAssertEqual(easyRun(heartRate: nil) { _ in 300 }.first?.advice, .easeOff)
    }

    func testSpokenNumbers() {
        XCTAssertEqual(LiveCoach.spokenTime(342), "5 minutes 42")
        XCTAssertEqual(LiveCoach.spokenTime(60), "1 minute")
        XCTAssertEqual(LiveCoach.spokenTime(45), "45 seconds")
        XCTAssertEqual(LiveCoach.spokenDistance(2500), "2.5 kilometers")
        XCTAssertEqual(LiveCoach.spokenDistance(1000), "1 kilometer")
        XCTAssertEqual(LiveCoach.spokenDistance(380), "400 meters")
    }

    func testEstimatedMaxHeartRate() {
        XCTAssertEqual(HeartRateLimits.estimatedMax(age: 48, runs: []), 174)
        let hard = RunSummary(id: UUID(), startDate: Date(), duration: 1500, distanceMeters: 5000, averageHeartRate: 171)
        XCTAssertEqual(HeartRateLimits.estimatedMax(age: nil, runs: [hard]), 190)
        XCTAssertNil(HeartRateLimits.estimatedMax(age: nil, runs: []))
    }

    // MARK: Routes for a session

    /// A straight-ish loop of about `km`, with `turns` turns and `climb` meters up per km.
    func route(km: Double, turns: Int, climbPerKm: Double, loop: Bool = true) -> Route {
        let n = 40
        var points: [RoutePoint] = []
        for i in 0...n {
            let f = Double(i) / Double(n)
            let angle = f * 2 * .pi
            let r = km * 1000 / (2 * .pi) / 111_000
            let elevation = 100 + (i % 2 == 0 ? 0 : climbPerKm * km / Double(n) * 2)
            points.append(RoutePoint(latitude: 52 + r * sin(angle), longitude: 13 + r * cos(angle) / 0.6157, elevation: elevation))
        }
        let maneuvers = (0..<turns).map { RouteManeuver(kind: .left, pointIndex: (($0 + 1) * n) / (turns + 1)) }
        return Route(name: "R", points: points, maneuvers: maneuvers, isLoop: loop, source: "test")
    }

    func testFlatRouteFitsIntervalsBetterThanAHillyOne() {
        let session = guided()
        let flat = RouteFit.evaluate(route(km: 5.5, turns: 2, climbPerKm: 1), for: session)
        let hilly = RouteFit.evaluate(route(km: 5.5, turns: 12, climbPerKm: 30), for: session)
        let short = RouteFit.evaluate(route(km: 3.5, turns: 2, climbPerKm: 1), for: session)
        XCTAssertGreaterThan(flat.score, hilly.score)
        XCTAssertGreaterThan(flat.score, short.score)
        XCTAssertGreaterThanOrEqual(flat.score, 85, "\(flat)")
        XCTAssertTrue(flat.pros.contains { $0.hasPrefix("Flat") })
        XCTAssertFalse(hilly.cons.isEmpty)
        XCTAssertTrue(short.cons.contains { $0.contains("short") }, "\(short)")
        XCTAssertEqual(RouteFit.ranked([route(km: 3, turns: 1, climbPerKm: 0), route(km: 5.5, turns: 1, climbPerKm: 0)], for: session).first?.route.distanceMeters ?? 0, 5500, accuracy: 300)
    }
}
