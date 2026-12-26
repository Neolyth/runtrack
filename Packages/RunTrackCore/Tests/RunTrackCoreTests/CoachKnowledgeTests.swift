import XCTest
@testable import RunTrackCore

/// The analytics know what the coach asked for: planned easy runs are not lost fitness.
final class CoachKnowledgeTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    /// Wednesday, 16 December 2026, 20:00.
    var now: Date { date(2026, 12, 16, hour: 20) }

    func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func run(_ date: Date, km: Double, pace: Double, heart: Double? = nil) -> RunSummary {
        RunSummary(id: UUID(), startDate: date, duration: km * pace, distanceMeters: km * 1000, averageHeartRate: heart)
    }

    func ago(_ days: Int, from date: Date? = nil) -> Date { (date ?? now).addingTimeInterval(Double(-days) * 86_400) }

    /// Hard running until `planStart` (2 November), three runs a week at 5:00 and faster.
    func before(_ planStart: Date, heart: Double? = nil) -> [RunSummary] {
        var list: [RunSummary] = []
        for week in 0..<16 {
            for day in [2, 4, 6] {
                list.append(run(ago(week * 7 + day, from: planStart), km: 6, pace: week == 3 ? 285 : 300, heart: heart))
            }
        }
        return list
    }

    /// A half marathon plan since 2 November, every session run as asked, easy ones slowly.
    func planned(heart: Double? = nil, slow: Double = 385) -> (plan: TrainingPlan, runs: [RunSummary]) {
        let start = date(2026, 11, 2, hour: 7)
        let history = before(start, heart: heart.map { $0 + 25 })
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4)
        let plan = PlanGenerator.makePlan(goal: goal, runs: history, now: start, calendar: calendar)
        let done = plan.allSessions.filter { $0.date < now }.map {
            run($0.date.addingTimeInterval(18 * 3600), km: $0.distanceKm, pace: slow, heart: heart)
        }
        return (plan, history + done)
    }

    func report(_ plan: TrainingPlan?, _ runs: [RunSummary]) -> ProgressReport {
        let knowledge = CoachKnowledge(plan: plan, runs: runs, now: now, calendar: calendar)
        return ProgressReport(runs: runs, anchor: plan?.fitnessAnchor(runs: runs, knowledge: knowledge), knowledge: knowledge, now: now, calendar: calendar)
    }

    func testPlannedEasyRunsAreNotLostSpeed() throws {
        let (plan, runs) = planned()
        // Without the coach's knowledge the same runs look like a loss.
        let blind = ProgressReport(runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(blind.verdict, .easing)

        let report = report(plan, runs)
        XCTAssertEqual(report.verdict, .steady)
        XCTAssertTrue(report.isBuildingEndurance)
        XCTAssertEqual(report.headline, "You're building endurance")
        let five = try XCTUnwrap(report.raceTimes.first)
        XCTAssertEqual(five.today, try XCTUnwrap(five.before), accuracy: 1)
        XCTAssertNotNil(report.speedHeldSince)
        let insights = report.insights()
        XCTAssertFalse(insights.contains { $0.topic == .raceTime })
        let reason = try XCTUnwrap(insights.first { $0.topic == .coach })
        XCTAssertTrue(reason.isGood)
        XCTAssertTrue(reason.text.contains("on purpose"), reason.text)
        XCTAssertTrue(reason.text.contains("not been tested since"), reason.text)
        let next = try XCTUnwrap(CoachKnowledge(plan: plan, runs: runs, now: now, calendar: calendar).nextFastSession)
        XCTAssertTrue(reason.text.contains(next.title), reason.text)
        XCTAssertNotNil(report.paceNote(weeks: 6))
    }

    func testTheSpeedAtTheStartOfThePlanCountsWithHeartRateToo() {
        // Easy runs at 140 after hard ones at 165.
        let (plan, runs) = planned(heart: 140)
        let report = report(plan, runs)
        XCTAssertNotNil(report.speedHeldSince)
        XCTAssertFalse(report.insights().contains { $0.topic == .raceTime && !$0.isGood })
    }

    func testAHardRunOutsideThePlanStillShowsALoss() throws {
        let (plan, runs) = planned()
        // An all-out 5 km that is a good deal slower than before, on a day without a session.
        let taken = Set(runs.map { calendar.startOfDay(for: $0.startDate) })
        let days = (1..<14).map { ago($0) }
        let free = try XCTUnwrap(days.first { !taken.contains(calendar.startOfDay(for: $0)) })
        let report = report(plan, runs + [run(free, km: 5, pace: 330)])
        XCTAssertNil(report.speedHeldSince)
        XCTAssertLessThan(try XCTUnwrap(report.fitnessGain), -1)
        // Still explained: the plan puts easy running first.
        XCTAssertFalse(report.insights().contains { $0.text.contains("One faster run a week") })
    }

    func testTheRaceCountsAsATest() {
        let best = run(date(2026, 9, 1), km: 5, pace: 270), race = run(date(2026, 11, 29, hour: 10), km: 5, pace: 300)
        let session = PlannedSession(date: calendar.startOfDay(for: race.startDate), kind: .race, title: "5K", summary: "", purpose: "", distanceKm: 5, steps: [])
        let week = PlanWeek(number: 1, startDate: date(2026, 11, 23, hour: 0), phase: .race, isRecoveryWeek: false, sessions: [session])
        let knowledge = CoachKnowledge(weeks: [week], runs: [best, race], now: now, calendar: calendar)
        XCTAssertTrue(SpeedEvidence.isTest(race, against: best, knowledge: knowledge))
        XCTAssertFalse(knowledge.wasMeantEasy(race.id))
    }

    func testEasyRunsByHeartRateWithoutAPlan() {
        // Hard running at 165 until 9 weeks ago, then only easy running at 140.
        var runs: [RunSummary] = []
        for week in 0..<30 {
            for day in [1, 3, 5] {
                runs.append(run(ago(week * 7 + day), km: 6, pace: week < 9 ? 390 : 300, heart: week < 9 ? 138 : 165))
            }
        }
        let easy = report(nil, runs)
        XCTAssertNotNil(easy.speedHeldSince)
        XCTAssertEqual(easy.fitnessGain ?? -9, 0, accuracy: 0.01)
        // The same pace at the old heart rate is a real loss.
        let tired = report(nil, runs.map { run($0.startDate, km: 6, pace: $0.duration / 6, heart: 165) })
        XCTAssertNil(tired.speedHeldSince)
        XCTAssertEqual(tired.verdict, .easing)
    }

    func testABreakIsNotHeld() {
        let runs = before(date(2026, 10, 5)) + [20, 10, 3].map { run(ago($0), km: 5, pace: 380, heart: 130) }
        XCTAssertNil(report(nil, runs).speedHeldSince)
    }

    func testTheWeeklyCheckKeepsTheFitness() throws {
        let (plan, runs) = planned()
        let adapted = PlanGenerator.adapt(plan, runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(try XCTUnwrap(adapted.assessment.vdot), try XCTUnwrap(plan.assessment.vdot), accuracy: 0.2)
        XCTAssertEqual(adapted.paces.vdot, plan.paces.vdot, accuracy: 0.2)
    }

    func testANewPlanKeepsWhatTheOldOneAsked() throws {
        let (plan, runs) = planned()
        let past = plan.weeksBehind(runs: runs, now: now, calendar: calendar)
        XCTAssertTrue(past.flatMap(\.sessions).allSatisfy { $0.date < now && $0.steps.isEmpty })
        let fresh = PlanGenerator.makePlan(goal: TrainingGoal(distance: .tenK, raceDate: date(2027, 4, 4)), runs: runs, now: now, calendar: calendar, pastWeeks: past)
        let knowledge = CoachKnowledge(plan: fresh, runs: runs, now: now, calendar: calendar)
        XCTAssertNotNil(knowledge.easyStretch)
        XCTAssertEqual(try XCTUnwrap(fresh.assessment.vdot), try XCTUnwrap(plan.assessment.vdot), accuracy: 0.2)
        // Plans saved by older versions have no past weeks.
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(fresh)) as? [String: Any])
        json["pastWeeks"] = nil
        XCTAssertNil(try JSONDecoder().decode(TrainingPlan.self, from: JSONSerialization.data(withJSONObject: json)).pastWeeks)
    }

    func testDistanceThePlanAskedFor() throws {
        // A usual week of 20 km, and 34 km in the last one.
        let usual = [8, 10, 15, 17, 22, 24, 29, 31, 36, 38].map { run(ago($0), km: 10, pace: 360) }
        let last = [1, 3].map { run(ago($0), km: 17, pace: 360) }
        let sessions = last.map { PlannedSession(date: calendar.startOfDay(for: $0.startDate), kind: .long, title: "Long run", summary: "", purpose: "", distanceKm: 16, steps: []) }
        let week = PlanWeek(number: 1, startDate: date(2026, 12, 14, hour: 0), phase: .base, isRecoveryWeek: false, sessions: sessions)
        let knowledge = CoachKnowledge(weeks: [week], runs: usual + last, now: now, calendar: calendar)
        let asked = ProgressReport(runs: usual + last, knowledge: knowledge, now: now, calendar: calendar)
        XCTAssertEqual(asked.load?.level, .jump)
        XCTAssertNotNil(asked.loadNote)
        XCTAssertEqual(asked.insights().first { $0.topic == .load }?.isGood, true)
        let unasked = ProgressReport(runs: usual + last, now: now, calendar: calendar)
        XCTAssertNil(unasked.loadNote)
        XCTAssertEqual(unasked.insights().first { $0.topic == .load }?.isGood, false)
    }

    func testTheCoachSeesWhatEachRunWasMeantToBe() {
        let (plan, runs) = planned()
        let context = Coach.context(plan: plan, runs: runs, now: now, calendar: calendar)
        XCTAssertTrue(context.contains("[planned: Easy run]"), context)
        XCTAssertTrue(context.contains("so slower paces are intended"))
    }

    func testMonthReviewKnowsThePlan() throws {
        let (plan, runs) = planned()
        let recap = MonthReview.recap(month: date(2026, 11, 1), runs: runs, plan: plan, now: now, calendar: calendar)
        XCTAssertGreaterThan(try XCTUnwrap(recap.planEasy), 8)
        XCTAssertEqual(recap.asPlanned, true)
        XCTAssertTrue(MonthReview.coachRequest(for: recap).contains("easy or long"))
    }
}
