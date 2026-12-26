import XCTest
@testable import RunTrackCore

final class TrainingPlanTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    /// Twelve weeks of three runs a week: 6, 8 and a longer run, at about 5:40 /km.
    func history(endingBefore now: Date, longKm: Double = 12, weeks: Int = 12) -> [RunSummary] {
        var runs: [RunSummary] = []
        for week in 0..<weeks {
            for (daysAgo, km, pace, hr) in [(1, 6.0, 345.0, 148.0), (3, 8.0, 330.0, 156.0), (5, longKm, 355.0, 145.0)] {
                let start = now.addingTimeInterval(-Double(week * 7 + daysAgo) * 86_400)
                runs.append(RunSummary(id: UUID(), startDate: start, duration: km * pace, distanceMeters: km * 1000, averageHeartRate: hr))
            }
        }
        return runs
    }

    // MARK: VDOT

    func testVDOTMatchesDanielsTables() {
        // Daniels: a 20:00 5K is about VDOT 49.8; 50:00 10K about 39.9.
        XCTAssertEqual(VDOT.from(meters: 5000, seconds: 1200)!, 49.8, accuracy: 0.4)
        XCTAssertEqual(VDOT.from(meters: 10000, seconds: 3000)!, 39.9, accuracy: 0.4)
    }

    func testRaceTimeRoundTrips() {
        let vdot = VDOT.from(meters: 21097.5, seconds: 6300)!
        XCTAssertEqual(VDOT.raceTime(meters: 21097.5, vdot: vdot), 6300, accuracy: 2)
        // Same fitness predicts a faster 10K than half pace.
        let tenK = VDOT.raceTime(meters: 10000, vdot: vdot)
        XCTAssertLessThan(tenK / 10, 6300 / 21.0975)
    }

    func testPacesAreOrderedFromEasyToFast() {
        let paces = TrainingPaces(vdot: 45, raceMeters: 21097.5, targetTime: nil)
        XCTAssertGreaterThan(paces.easy.slow, paces.easy.fast)
        XCTAssertGreaterThan(paces.easy.fast, paces.marathon.fast)
        XCTAssertGreaterThan(paces.marathon.fast, paces.threshold.fast)
        XCTAssertGreaterThan(paces.threshold.fast, paces.interval.fast)
        XCTAssertGreaterThan(paces.interval.fast, paces.repetition.fast)
        // VDOT 45: threshold about 4:31 /km in Daniels' tables.
        XCTAssertEqual((paces.threshold.fast + paces.threshold.slow) / 2, 271, accuracy: 8)
    }

    // MARK: Assessment

    func testAssessmentReadsVolumeLongRunAndConsistency() {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4, longRunWeekday: 1)
        let a = FitnessAssessor.assess(runs: history(endingBefore: now), goal: goal, now: now, calendar: calendar)
        XCTAssertEqual(a.weeklyKmLast4, 26, accuracy: 0.1)
        XCTAssertEqual(a.longestRunKm, 12, accuracy: 0.01)
        XCTAssertEqual(a.consistency, 1, accuracy: 0.01)
        XCTAssertNotNil(a.vdot)
        XCTAssertTrue(a.has(.consistency, .strength))
        XCTAssertTrue(a.has(.endurance, .strength))
        // Long runs are 11 bpm below the faster runs.
        XCTAssertTrue(a.has(.easyEffort, .strength))
    }

    func testNoRunsMeansStartingFresh() {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .fiveK, raceDate: date(2027, 3, 1))
        let a = FitnessAssessor.assess(runs: [], goal: goal, now: now, calendar: calendar)
        XCTAssertNil(a.vdot)
        XCTAssertTrue(a.has(.start))
        let plan = PlanGenerator.makePlan(goal: goal, runs: [], now: now, calendar: calendar)
        XCTAssertFalse(plan.weeks.isEmpty)
        XCTAssertEqual(plan.raceSession?.kind, .race)
    }

    func testShortLongRunIsAFocus() {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .marathon, raceDate: date(2027, 5, 16))
        let a = FitnessAssessor.assess(runs: history(endingBefore: now, longKm: 9), goal: goal, now: now, calendar: calendar)
        XCTAssertTrue(a.has(.endurance))
    }

    // MARK: Plan

    func testPhasesEndWithTaperAndRace() {
        let layout = PlanGenerator.phases(weeks: 23, distance: .half)
        XCTAssertEqual(layout.count, 23)
        XCTAssertEqual(layout.last, .race)
        XCTAssertEqual(layout[21], .taper)
        XCTAssertEqual(layout.first, .base)
        XCTAssertTrue(layout.contains(.build))
        XCTAssertTrue(layout.contains(.peak))
        // Phases never go backwards.
        let order: [PlanPhase] = [.base, .build, .peak, .taper, .race]
        let ranks = layout.map { order.firstIndex(of: $0)! }
        XCTAssertEqual(ranks, ranks.sorted())
        XCTAssertEqual(PlanGenerator.phases(weeks: 1, distance: .marathon), [.race])
    }

    func testHalfMarathonPlan() {
        let now = date(2026, 12, 9) // a Wednesday
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16, hour: 9), targetTime: 6600, runsPerWeek: 4, longRunWeekday: 1)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar)

        XCTAssertEqual(plan.weeks.count, 23)
        XCTAssertEqual(plan.weeks.last?.phase, .race)
        // Nothing planned before today.
        XCTAssertTrue(plan.allSessions.allSatisfy { $0.date >= calendar.startOfDay(for: now) })
        // The race is the last session, on race day.
        let race = plan.allSessions.last!
        XCTAssertEqual(race.kind, .race)
        XCTAssertTrue(calendar.isDate(race.date, inSameDayAs: goal.raceDate))
        // Four runs in a normal week, long run on Sunday.
        let week5 = plan.weeks[4]
        XCTAssertEqual(week5.sessions.count, 4)
        let long = week5.sessions.first { $0.kind == .long }!
        XCTAssertEqual(calendar.component(.weekday, from: long.date), 1)
        // Distance builds, and no normal week jumps more than about 10%.
        var previous: Double?
        for week in plan.weeks where [.base, .build, .peak].contains(week.phase) && !week.isRecoveryWeek && week.number > 1 {
            if let previous { XCTAssertLessThanOrEqual(week.plannedKm, previous * 1.2 + 1, "week \(week.number)") }
            previous = week.plannedKm
        }
        let peakWeekKm = plan.weeks.filter { $0.phase == .peak }.map(\.plannedKm).max()!
        XCTAssertGreaterThan(peakWeekKm, plan.weeks[1].plannedKm)
        // Longest run reaches race-ready distance.
        let longest = plan.allSessions.filter { $0.kind == .long }.map(\.distanceKm).max()!
        XCTAssertGreaterThanOrEqual(longest, 16)
        XCTAssertLessThanOrEqual(longest, 21)
        // Recovery weeks are lighter than the week before.
        for (i, week) in plan.weeks.enumerated() where week.isRecoveryWeek && i > 0 {
            XCTAssertLessThan(week.plannedKm, plan.weeks[i - 1].plannedKm)
        }
        // Taper is lighter than peak.
        let taper = plan.weeks.first { $0.phase == .taper }!
        XCTAssertLessThan(taper.plannedKm, peakWeekKm)
        // Quality sessions show up once the base phase is over.
        XCTAssertTrue(plan.weeks.filter { $0.phase == .build }.allSatisfy { $0.sessions.contains { $0.kind.isQuality } })
        // Race pace comes from the target time.
        XCTAssertEqual((plan.paces.race.fast + plan.paces.race.slow) / 2, 6600 / 21.0975, accuracy: 1)
    }

    func testStructuredSessionStepsAddUp() {
        let paces = TrainingPaces(vdot: 45, raceMeters: 10000, targetTime: nil)
        let session = PlanGenerator.reps(title: "Intervals", kind: .intervals, count: 5, meters: 800, pace: paces.interval, recover: 120, paces: paces, date: Date(), purpose: "")
        XCTAssertEqual(session.steps.first?.kind, .warmup)
        XCTAssertEqual(session.steps.last?.kind, .cooldown)
        XCTAssertEqual(session.steps.filter { $0.kind == .run }.count, 5)
        XCTAssertEqual(session.steps.filter { $0.kind == .recover }.count, 4)
        XCTAssertEqual(Set(session.steps.map(\.id)).count, session.steps.count)
        XCTAssertEqual(session.distanceKm, 9, accuracy: 0.6) // 3.5 km warm up and cool down, 4 km of reps, about 1.3 km of jogs
    }

    func testSixRunsAWeekWithSaturdayLongRun() {
        let now = date(2026, 12, 7) // Monday
        let goal = TrainingGoal(distance: .tenK, raceDate: date(2027, 3, 20), runsPerWeek: 6, longRunWeekday: 7)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar)
        let week = plan.weeks[2]
        XCTAssertEqual(week.sessions.count, 6)
        XCTAssertEqual(Set(week.sessions.map { calendar.startOfDay(for: $0.date) }).count, 6)
        let long = week.sessions.first { $0.kind == .long }!
        XCTAssertEqual(calendar.component(.weekday, from: long.date), 7)
    }

    // MARK: Progress and adaptation

    func testStatusesMatchRunsToSessions() {
        let now = date(2026, 12, 7, hour: 6) // Monday
        let goal = TrainingGoal(distance: .tenK, raceDate: date(2027, 3, 21), runsPerWeek: 3, longRunWeekday: 1)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar)
        let week = plan.weeks[0].sessions // Tue, Thu, Sun
        XCTAssertEqual(week.count, 3)
        // Ran on Tuesday, and Friday instead of Thursday. Sunday's long run missed. Now it is next Tuesday.
        let runs = [
            RunSummary(id: UUID(), startDate: week[0].date.addingTimeInterval(18 * 3600), duration: 1800, distanceMeters: 5000),
            RunSummary(id: UUID(), startDate: week[1].date.addingTimeInterval(86_400 + 7 * 3600), duration: 1800, distanceMeters: 5000),
        ]
        let later = date(2026, 12, 15, hour: 12)
        let statuses = plan.statuses(runs: runs, now: later, calendar: calendar)
        XCTAssertNotNil(statuses[week[0].id]?.run)
        XCTAssertNotNil(statuses[week[1].id]?.run)
        XCTAssertEqual(statuses[week[2].id], .missed)
        let today = plan.weeks[1].sessions.first { calendar.isDate($0.date, inSameDayAs: later) }!
        XCTAssertEqual(statuses[today.id], .today)
    }

    func testAdaptHoldsLoadAfterAMissedWeek() {
        let start = date(2026, 12, 7, hour: 6)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4, longRunWeekday: 1)
        let past = history(endingBefore: start)
        let plan = PlanGenerator.makePlan(goal: goal, runs: past, now: start, calendar: calendar)
        let originalWeek3 = plan.weeks[2].plannedKm

        // Week 1 done in full.
        var runs = past
        for session in plan.weeks[0].sessions {
            runs.append(RunSummary(id: UUID(), startDate: session.date.addingTimeInterval(7 * 3600), duration: session.distanceKm * 330, distanceMeters: session.distanceKm * 1000))
        }
        let week2 = date(2026, 12, 14, hour: 8)
        let adapted = PlanGenerator.adapt(plan, runs: runs, now: week2, calendar: calendar)
        XCTAssertTrue(adapted.adjustments.contains { $0.text.contains("On track") }, "\(adapted.adjustments)")
        // Adapting again in the same week changes nothing.
        XCTAssertEqual(PlanGenerator.adapt(adapted, runs: runs, now: week2.addingTimeInterval(3600), calendar: calendar), adapted)

        // Week 2 skipped entirely: week 3 eases back instead of building.
        let week3 = date(2026, 12, 21, hour: 8)
        let eased = PlanGenerator.adapt(adapted, runs: runs, now: week3, calendar: calendar)
        let newNotes = eased.adjustments.dropFirst(adapted.adjustments.count)
        XCTAssertTrue(newNotes.contains { $0.text.contains("light") }, "\(newNotes)")
        XCTAssertLessThan(eased.weeks[2].plannedKm, originalWeek3)
        // Past weeks are untouched; the race is still there.
        XCTAssertEqual(eased.weeks[0], adapted.weeks[0])
        XCTAssertEqual(eased.raceSession?.kind, .race)
        XCTAssertEqual(eased.weeks.count, plan.weeks.count)
    }

    func testAdaptSpeedsUpPacesWhenRunsGetFaster() {
        let start = date(2026, 12, 7, hour: 6)
        let goal = TrainingGoal(distance: .tenK, raceDate: date(2027, 4, 11), runsPerWeek: 3, longRunWeekday: 1)
        let past = history(endingBefore: start)
        let plan = PlanGenerator.makePlan(goal: goal, runs: past, now: start, calendar: calendar)
        var runs = past
        // A fast 8 km in week 1.
        runs.append(RunSummary(id: UUID(), startDate: plan.weeks[0].sessions[0].date.addingTimeInterval(7 * 3600), duration: 8 * 285, distanceMeters: 8000))
        for session in plan.weeks[0].sessions.dropFirst() {
            runs.append(RunSummary(id: UUID(), startDate: session.date.addingTimeInterval(7 * 3600), duration: session.distanceKm * 340, distanceMeters: session.distanceKm * 1000))
        }
        let adapted = PlanGenerator.adapt(plan, runs: runs, now: date(2026, 12, 14, hour: 8), calendar: calendar)
        XCTAssertGreaterThan(adapted.paces.vdot, plan.paces.vdot)
        XCTAssertLessThan(adapted.paces.easy.fast, plan.paces.easy.fast)
        XCTAssertTrue(adapted.adjustments.contains { $0.text.contains("quicker") })
    }

    // MARK: Guide

    func testSessionGuideStepsThroughDistanceAndTime() {
        var guide = SessionGuide(steps: [
            WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 1000),
            WorkoutStep(id: 1, kind: .run, label: "Fast", seconds: 60, pace: PaceRange(fast: 240, slow: 250)),
            WorkoutStep(id: 2, kind: .cooldown, label: "Cool down", meters: 500),
        ])
        XCTAssertEqual(guide.current?.label, "Warm up")
        XCTAssertFalse(guide.update(elapsed: 300, meters: 900))
        XCTAssertEqual(guide.remainingText(elapsed: 300, meters: 900), "100 m left")
        XCTAssertTrue(guide.update(elapsed: 330, meters: 1000))
        XCTAssertEqual(guide.current?.label, "Fast")
        XCTAssertEqual(guide.remainingText(elapsed: 345, meters: 1060), "0:45 left")
        // 245 s/km over the step so far: on pace.
        XCTAssertEqual(guide.feedback(elapsed: 330 + 49, meters: 1200), .onPace)
        XCTAssertEqual(guide.feedback(elapsed: 330 + 60, meters: 1200), .tooSlow)
        XCTAssertTrue(guide.update(elapsed: 390, meters: 1250))
        XCTAssertEqual(guide.current?.label, "Cool down")
        guide.advance(elapsed: 400, meters: 1300)
        XCTAssertTrue(guide.isFinished)
        XCTAssertNil(guide.current)
    }

    // MARK: Coach

    func testCoachRequestAndResponse() throws {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4, raceName: "Vienna City Half")
        let runs = history(endingBefore: now)
        let plan = PlanGenerator.makePlan(goal: goal, runs: runs, now: now, calendar: calendar)
        let context = Coach.context(plan: plan, runs: runs, now: now, calendar: calendar)
        XCTAssertTrue(context.contains("Vienna City Half"))
        XCTAssertTrue(context.contains("<- this week"))

        let body = try Coach.requestBody(context: context, conversation: [CoachMessage(role: .user, text: Coach.planReviewRequest)])
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        XCTAssertEqual(json["model"] as? String, "claude-opus-5-5")
        let messages = json["messages"] as! [[String: Any]]
        XCTAssertEqual(messages.count, 1)
        XCTAssertTrue((messages[0]["content"] as! String).contains("Vienna City Half"))

        let response = #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":" Great start. "}],"stop_reason":"end_turn"}"#
        XCTAssertEqual(try Coach.parseResponse(Data(response.utf8)), "Great start.")
        let refusal = #"{"content":[],"stop_reason":"refusal"}"#
        XCTAssertThrowsError(try Coach.parseResponse(Data(refusal.utf8)))
        let error = #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#
        XCTAssertThrowsError(try Coach.parseResponse(Data(error.utf8))) { XCTAssertEqual($0 as? Coach.ResponseError, .api("invalid x-api-key")) }

        XCTAssertFalse(Coach.offlineReview(plan: plan, now: now, calendar: calendar).isEmpty)
        let watch = WatchPlan(plan: plan, now: now, calendar: calendar)
        XCTAssertFalse(watch.sessions.isEmpty)
        XCTAssertTrue(watch.sessions.allSatisfy { $0.date < now.addingTimeInterval(15 * 86_400) })
    }

    // MARK: Today's session on the Watch

    private func planned(_ day: Date, _ title: String) -> PlannedSession {
        PlannedSession(date: calendar.startOfDay(for: day), kind: .easy, title: title, summary: "", purpose: "", distanceKm: 6, steps: [])
    }

    private func run(_ start: Date, km: Double = 6, source: String = "RunTrack") -> RunSummary {
        RunSummary(id: UUID(), startDate: start, duration: km * 340, distanceMeters: km * 1000, sourceName: source)
    }

    func testWatchMarksTodaysSessionDoneAfterARun() throws {
        let now = date(2026, 12, 26)
        let watch = WatchPlan(goalTitle: "", raceDate: now, sessions: [planned(now, "Easy"), planned(date(2026, 12, 28), "Long")])

        XCTAssertEqual(watch.today(now, runs: [], calendar: calendar)?.isDone, false)
        // Yesterday's run and one of a few hundred meters do not count.
        let others = [run(date(2026, 12, 25)), run(date(2026, 12, 26, hour: 8), km: 0.4)]
        XCTAssertEqual(watch.today(now, runs: others, calendar: calendar)?.isDone, false)

        let mine = run(date(2026, 12, 26, hour: 9))
        let done = try XCTUnwrap(watch.today(now, runs: others + [mine], calendar: calendar))
        XCTAssertTrue(done.isDone)
        XCTAssertEqual(done.run, mine)
        XCTAssertEqual(watch.next(after: now, calendar: calendar)?.title, "Long")
        XCTAssertNil(watch.today(date(2026, 12, 27), runs: [mine], calendar: calendar))
        XCTAssertEqual(watch.today(date(2026, 12, 28), runs: [mine], calendar: calendar)?.isDone, false)
    }

    func testOneRunCountsForOneOfTwoSessionsOnTheWatch() {
        let now = date(2026, 12, 26)
        let watch = WatchPlan(goalTitle: "", raceDate: now, sessions: [planned(now, "Morning"), planned(now, "Evening")])
        let start = date(2026, 12, 26, hour: 8)
        // The Watch's own record and its copy in Health are the same run.
        let copies = [run(start), run(start.addingTimeInterval(5), source: "Health")]
        XCTAssertEqual(watch.today(now, runs: copies, calendar: calendar)?.session.title, "Evening")
        XCTAssertEqual(watch.today(now, runs: copies, calendar: calendar)?.isDone, false)
        XCTAssertEqual(watch.today(now, runs: copies + [run(date(2026, 12, 26, hour: 17))], calendar: calendar)?.isDone, true)
    }

    func testWatchTakesDoneSessionsFromTheIPhone() throws {
        let now = date(2026, 12, 9)
        let plan = PlanGenerator.makePlan(goal: TrainingGoal(distance: .half, raceDate: date(2027, 5, 16)), runs: history(endingBefore: now), now: now, calendar: calendar)
        let first = try XCTUnwrap(plan.allSessions.first { $0.date > now })
        let runs = [run(first.date.addingTimeInterval(9 * 3600))]
        let watch = WatchPlan(plan: plan, now: first.date, runs: runs, calendar: calendar)
        XCTAssertEqual(watch.doneIDs, [first.id])
        XCTAssertEqual(watch.today(first.date, runs: [], calendar: calendar)?.isDone, true)
        XCTAssertNil(WatchPlan(plan: plan, now: now, calendar: calendar).doneIDs)

        // A plan sent by an older iPhone app has no such list.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(watch)) as? [String: Any])
        json["doneIDs"] = nil
        XCTAssertNil(try JSONDecoder().decode(WatchPlan.self, from: JSONSerialization.data(withJSONObject: json)).doneIDs)
    }

    // MARK: Duplicates, calibration and reacting to each run

    func testDuplicatesDoNotDoubleTheVolume() {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16))
        let runs = history(endingBefore: now)
        let copies = runs.map { RunSummary(id: UUID(), startDate: $0.startDate.addingTimeInterval(20), duration: $0.duration, distanceMeters: $0.distanceMeters, sourceName: "Strava") }
        let clean = FitnessAssessor.assess(runs: runs, goal: goal, now: now, calendar: calendar)
        let doubled = FitnessAssessor.assess(runs: runs + copies, goal: goal, now: now, calendar: calendar, duplicatesMerged: copies.count)
        XCTAssertEqual(doubled.weeklyKmLast4, clean.weeklyKmLast4, accuracy: 0.01)
        XCTAssertTrue(doubled.has(.data))
    }

    func testCalibrationOverridesTheStartingPoint() {
        let now = date(2026, 12, 9)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4)
        let calibration = PlanCalibration(weeklyKm: 13, longestRunKm: 6, vdot: 38, dataIssues: ["Two runs on 1 Dec were the same run."])
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar, calibration: calibration)
        XCTAssertEqual(plan.assessment.weeklyKmLast4, 13)
        XCTAssertEqual(plan.assessment.vdot, 38)
        XCTAssertEqual(plan.paces.vdot, 38)
        XCTAssertTrue(plan.assessment.findings.first { $0.area == .data }?.detail.contains("same run") ?? false)
        XCTAssertTrue(plan.assessment.has(.endurance)) // 6 km is short for a half
        XCTAssertLessThan(plan.weeks[1].plannedKm, 20)
    }

    func testReactingToALongRunShortensTheNextEasyRun() {
        let now = date(2026, 12, 7, hour: 6) // Monday
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4, longRunWeekday: 1)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar)
        let week = plan.weeks[0].sessions // Tue, Wed, Fri, Sun
        let tuesday = week[0]
        let run = RunSummary(id: UUID(), startDate: tuesday.date.addingTimeInterval(18 * 3600), duration: (tuesday.distanceKm + 4) * 420, distanceMeters: (tuesday.distanceKm + 4) * 1000)
        let later = tuesday.date.addingTimeInterval(20 * 3600)
        XCTAssertEqual(PlanGenerator.unreviewedRuns(in: plan, runs: [run], now: later).map(\.id), [run.id])
        let result = PlanGenerator.react(plan, to: run, runs: [run], now: later, calendar: calendar)
        XCTAssertEqual(result.notes.count, 1, "\(result.notes)")
        XCTAssertLessThan(result.plan.weeks[0].sessions[1].distanceKm, week[1].distanceKm)
        XCTAssertEqual(result.plan.weeks[0].sessions[1].id, week[1].id)
        XCTAssertTrue(PlanGenerator.unreviewedRuns(in: result.plan, runs: [run], now: later).isEmpty)
    }

    func testMissedKeySessionMovesToALaterEasyDay() {
        let now = date(2026, 12, 7, hour: 6)
        let goal = TrainingGoal(distance: .tenK, raceDate: date(2027, 1, 31), runsPerWeek: 4, longRunWeekday: 1)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history(endingBefore: now), now: now, calendar: calendar)
        guard let w = plan.weeks.firstIndex(where: { $0.sessions.first?.kind.isQuality == true }) else { return XCTFail("no week starting with a quality session") }
        let key = plan.weeks[w].sessions[0]
        let wednesdayEvening = calendar.date(byAdding: .day, value: 1, to: key.date)!.addingTimeInterval(20 * 3600)
        let result = PlanGenerator.rescheduleMissed(plan, runs: [], now: wednesdayEvening, calendar: calendar)
        XCTAssertEqual(result.notes.count, 1, "\(plan.weeks[w].sessions.map(\.title))")
        let moved = result.plan.weeks[w].sessions.first { $0.id == key.id }!
        XCTAssertGreaterThan(moved.date, wednesdayEvening)
        XCTAssertEqual(result.plan.weeks[w].sessions.count, plan.weeks[w].sessions.count - 1)
        // Running it again changes nothing more.
        XCTAssertTrue(PlanGenerator.rescheduleMissed(result.plan, runs: [], now: wednesdayEvening, calendar: calendar).notes.isEmpty)
    }

    func testStructuredRequestAndCalibrationParsing() throws {
        let body = try Coach.requestBody(context: "facts", conversation: [CoachMessage(role: .user, text: "Check")],
                                         replyLanguage: "German", schema: Coach.calibrationSchema)
        let json = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        let config = json["output_config"] as! [String: Any]
        XCTAssertEqual((config["format"] as? [String: Any])?["type"] as? String, "json_schema")
        let content = (json["messages"] as! [[String: Any]])[0]["content"] as! String
        XCTAssertTrue(content.hasSuffix("(Please answer in German.)"))
        let parsed = try Coach.parseCalibration(#"{"weeklyKm": 21.5, "longestRunKm": 12, "vdot": 0, "dataIssues": ["Strava and Runna copies."]}"#)
        XCTAssertEqual(parsed, PlanCalibration(weeklyKm: 21.5, longestRunKm: 12, vdot: 0, dataIssues: ["Strava and Runna copies."]))
        // Old saved plans without the new fields still load.
        let now = date(2026, 12, 9)
        var plan = PlanGenerator.makePlan(goal: TrainingGoal(distance: .fiveK, raceDate: date(2027, 3, 1)), runs: [], now: now, calendar: calendar)
        plan.reviewedRunIDs = nil
        plan.calibration = nil
        let data = try JSONEncoder().encode(plan)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var assessment = object["assessment"] as! [String: Any]
        assessment.removeValue(forKey: "duplicatesMerged")
        assessment.removeValue(forKey: "calibrated")
        object["assessment"] = assessment
        let old = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNoThrow(try JSONDecoder().decode(TrainingPlan.self, from: old))
    }
}
