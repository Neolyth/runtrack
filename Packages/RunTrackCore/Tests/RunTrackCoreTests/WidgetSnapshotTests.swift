import XCTest
@testable import RunTrackCore

final class WidgetSnapshotTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func run(_ date: Date, km: Double) -> RunSummary {
        RunSummary(id: UUID(), startDate: date, duration: km * 330, distanceMeters: km * 1000)
    }

    /// Friday 25 December 2026; the week starts on Monday the 21st.
    private var now: Date { date(2026, 12, 25) }

    func testWeekSoFar() {
        let runs = [run(date(2026, 12, 22), km: 6), run(date(2026, 12, 24), km: 8), run(date(2026, 12, 16), km: 10)]
        let day = WidgetSnapshot(runs: runs, plan: nil, weeklyGoalKm: 20, now: now, calendar: calendar).day(now, calendar: calendar)
        XCTAssertEqual(day.meters, 14_000, accuracy: 0.1)
        XCTAssertEqual(day.runCount, 2)
        XCTAssertEqual(day.dayMeters.map { $0 / 1000 }, [0, 6, 0, 8, 0, 0, 0])
        XCTAssertEqual(day.todayIndex, 4)
        XCTAssertEqual(day.progress, 0.7, accuracy: 0.001)
        XCTAssertEqual(day.metersToGo, 6000, accuracy: 0.1)
        XCTAssertFalse(day.hasReachedGoal)
        XCTAssertEqual(day.streak, 2)
        XCTAssertEqual(day.lastRun?.start, date(2026, 12, 24))
        XCTAssertNil(day.next)
        XCTAssertNil(day.daysToRace)
    }

    func testTurnsOverWhileTheAppStaysClosed() {
        let snapshot = WidgetSnapshot(runs: [run(date(2026, 12, 22), km: 6)], plan: nil, weeklyGoalKm: 20, now: now, calendar: calendar)
        let monday = snapshot.day(date(2026, 12, 28, hour: 0), calendar: calendar)
        XCTAssertEqual(monday.meters, 0)
        XCTAssertEqual(monday.runCount, 0)
        XCTAssertEqual(monday.todayIndex, 0)
        XCTAssertEqual(monday.streak, 1, "The new week can still continue the streak")
        XCTAssertEqual(snapshot.day(date(2027, 1, 4), calendar: calendar).streak, 0, "A whole week without a run ends it")
    }

    func testStreakFromLastWeekEndsAfterThisOne() {
        let snapshot = WidgetSnapshot(runs: [run(date(2026, 12, 16), km: 6)], plan: nil, weeklyGoalKm: 20, now: now, calendar: calendar)
        XCTAssertEqual(snapshot.day(now, calendar: calendar).streak, 1)
        XCTAssertEqual(snapshot.day(date(2026, 12, 28), calendar: calendar).streak, 0)
    }

    func testPlanGivesGoalNextSessionAndRace() throws {
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 4, longRunWeekday: 1)
        let plan = PlanGenerator.makePlan(goal: goal, runs: [], now: date(2026, 12, 14), calendar: calendar)
        let week = try XCTUnwrap(plan.week(containing: now, calendar: calendar))
        let upcoming = plan.allSessions.filter { $0.date >= calendar.startOfDay(for: now) }
        let first = try XCTUnwrap(upcoming.first)

        let snapshot = WidgetSnapshot(runs: [], plan: plan, weeklyGoalKm: 20, now: now, calendar: calendar)
        let day = snapshot.day(now, calendar: calendar)
        XCTAssertEqual(day.goalKm, week.plannedKm)
        XCTAssertEqual(day.next?.date, first.date)
        XCTAssertEqual(day.next?.title, first.title)
        XCTAssertEqual(day.daysToRace, plan.daysToGo(from: now, calendar: calendar))

        // Once that session is run, the widget moves on to the next one.
        let after = WidgetSnapshot(runs: [run(first.date, km: 6)], plan: plan, weeklyGoalKm: 20, now: first.date, calendar: calendar)
        XCTAssertEqual(after.day(first.date, calendar: calendar).next?.date, upcoming[1].date)

        // Next week has its own goal, and yesterday's session is no longer next.
        let later = date(2026, 12, 29)
        let next = snapshot.day(later, calendar: calendar)
        XCTAssertEqual(next.goalKm, plan.week(containing: later, calendar: calendar)?.plannedKm)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(next.next).date, calendar.startOfDay(for: later))
    }

    /// Three planned runs of 16.5 km together, all done, with 16.2 km on the watch.
    func testWeekIsCompleteOnceEveryPlannedRunIsDone() throws {
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 16), runsPerWeek: 3, longRunWeekday: 7)
        var plan = PlanGenerator.makePlan(goal: goal, runs: [], now: date(2026, 12, 14), calendar: calendar)
        let w = try XCTUnwrap(plan.weeks.firstIndex { calendar.isDate($0.startDate, inSameDayAs: date(2026, 12, 21)) })
        let days = [date(2026, 12, 22), date(2026, 12, 24), date(2026, 12, 26)]
        plan.weeks[w].sessions = zip(days, [6, 3.5, 7]).map { day, km in
            PlannedSession(date: calendar.startOfDay(for: day), kind: .easy, title: "Run", summary: "", purpose: "", distanceKm: km, steps: [])
        }
        let saturday = date(2026, 12, 26, hour: 12)
        func day(_ kms: [Double]) -> WidgetDay {
            WidgetSnapshot(runs: zip(days, kms).map { run($0, km: $1) }, plan: plan, weeklyGoalKm: 20, now: saturday, calendar: calendar)
                .day(saturday, calendar: calendar)
        }

        let done = day([5.5, 3.7, 7])
        XCTAssertEqual(done.goalKm, 16.5)
        XCTAssertTrue(done.isPlanDone)
        XCTAssertTrue(done.hasReachedGoal)
        XCTAssertEqual(done.progress, 1)
        XCTAssertEqual(done.metersToGo, 0)

        let oneLeft = day([6, 3.5])
        XCTAssertFalse(oneLeft.hasReachedGoal, "The long run is still to come")
        XCTAssertEqual(oneLeft.metersToGo, 7000, accuracy: 0.1)

        XCTAssertFalse(day([5.5, 3.7, 2]).hasReachedGoal, "Cutting the long run short does not finish the week")

        plan.weeks[w].sessions = []
        XCTAssertFalse(day([]).isPlanDone, "A week without sessions has nothing to finish")
    }

    func testSnapshotFromAnOlderVersionStillLoads() {
        let json = #"{"goalKm":20,"sessions":[],"streak":0,"weekGoals":[{"km":17,"weekStart":0}],"weekRuns":[]}"#
        XCTAssertEqual(WidgetSnapshot.decode(Data(json.utf8))?.weekGoals.first?.km, 17)
    }

    func testGoalKilometers() {
        XCTAssertEqual(RunFormat.goalKilometers(20), "20")
        XCTAssertEqual(RunFormat.goalKilometers(16.96), "17")
        XCTAssertEqual(RunFormat.goalKilometers(16.5).filter(\.isNumber), "165")
    }

    func testZeroGoalAndSavedCopy() {
        let snapshot = WidgetSnapshot(runs: [run(now, km: 5)], plan: nil, weeklyGoalKm: 0, now: now, calendar: calendar)
        XCTAssertEqual(snapshot.day(now, calendar: calendar).progress, 0)
        XCTAssertFalse(snapshot.day(now, calendar: calendar).hasReachedGoal)
        XCTAssertEqual(snapshot.encoded().flatMap(WidgetSnapshot.decode), snapshot)
    }

    func testRefreshDates() {
        XCTAssertEqual(WidgetSnapshot.refreshDates(from: now, days: 2, calendar: calendar),
                       [now, date(2026, 12, 26, hour: 0), date(2026, 12, 27, hour: 0)])
    }
}
