import XCTest
@testable import RunTrackCore

final class PlanEditsTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func history(endingBefore now: Date) -> [RunSummary] {
        var runs: [RunSummary] = []
        for week in 0..<12 {
            for (daysAgo, km) in [(1, 6.0), (3, 8.0), (5, 12.0)] {
                let start = now.addingTimeInterval(-Double(week * 7 + daysAgo) * 86_400)
                runs.append(RunSummary(id: UUID(), startDate: start, duration: km * 340, distanceMeters: km * 1000))
            }
        }
        return runs
    }

    func weekday(_ d: Date) -> Int { calendar.component(.weekday, from: d) }

    /// Three runs a week, long run on Saturday: Monday, Wednesday, Saturday. Made a week ago,
    /// with that week run in full; now is Sunday evening.
    func setUp3() -> (plan: TrainingPlan, runs: [RunSummary], now: Date) {
        let start = date(2026, 12, 14, hour: 7)
        let goal = TrainingGoal(distance: .half, raceDate: date(2027, 5, 15, hour: 9), runsPerWeek: 3, longRunWeekday: 7)
        var runs = history(endingBefore: start)
        let plan = PlanGenerator.makePlan(goal: goal, runs: runs, now: start, calendar: calendar)
        for s in plan.weeks[0].sessions {
            runs.append(RunSummary(id: UUID(), startDate: s.date.addingTimeInterval(3600), duration: s.distanceKm * 340, distanceMeters: s.distanceKm * 1000))
        }
        return (plan, runs, date(2026, 12, 20, hour: 21))
    }

    func testMovingTomorrowsRunShiftsTheNextOneForRecovery() {
        let (plan, runs, now) = setUp3()
        let week = plan.weeks[1].sessions
        XCTAssertEqual(week.map { weekday($0.date) }, [2, 4, 7]) // Mon, Wed, Sat
        let monday = week[0]
        let (moved, moves) = PlanGenerator.move(plan, sessionID: monday.id, to: date(2026, 12, 22), shiftFollowing: true, runs: runs, now: now, calendar: calendar)

        // Monday's run goes to Tuesday, Wednesday's to Thursday for a day of rest, Saturday stays.
        XCTAssertEqual(moves.count, 2)
        XCTAssertEqual(moves[0].sessionID, monday.id)
        let after = moved.weeks[1].sessions
        XCTAssertEqual(after.map { weekday($0.date) }, [3, 5, 7])
        XCTAssertEqual(after[0].id, monday.id)
        XCTAssertEqual(calendar.component(.hour, from: after[0].date), calendar.component(.hour, from: monday.date))
        XCTAssertEqual(after[0].movedFrom, calendar.startOfDay(for: monday.date))
        XCTAssertEqual(moved.allSessions.count, plan.allSessions.count)
        XCTAssertTrue(moved.adjustments.last!.text.contains("moves from"))

        // The weekly update on Monday keeps the runner's days.
        let adapted = PlanGenerator.adapt(moved, runs: runs, now: date(2026, 12, 21, hour: 8), calendar: calendar)
        XCTAssertEqual(adapted.weeks[1].sessions.map { weekday($0.date) }, [3, 5, 7])
        XCTAssertEqual(adapted.weeks[1].sessions[0].id, monday.id)
        XCTAssertEqual(adapted.weeks[2].sessions.map { weekday($0.date) }, [2, 4, 7], "later weeks keep the usual days")
        // Still before the race and nothing duplicated.
        XCTAssertEqual(adapted.allSessions.count, plan.allSessions.count)
    }

    func testMovingWithoutShiftSwapsWithTheRunOnThatDay() {
        let (plan, runs, now) = setUp3()
        let week = plan.weeks[1].sessions
        let (moved, moves) = PlanGenerator.move(plan, sessionID: week[0].id, to: week[1].date, shiftFollowing: false, runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(moves.count, 2)
        let after = moved.weeks[1].sessions
        XCTAssertEqual(after.map(\.id), [week[1].id, week[0].id, week[2].id])
        XCTAssertEqual(after.map { weekday($0.date) }, [2, 4, 7])
    }

    func testShiftsStayInTheirWeek() {
        let (plan, runs, now) = setUp3()
        let week = plan.weeks[1].sessions
        // Wednesday's run to Friday: Saturday's long run moves to Sunday for a day between.
        let (moved, _) = PlanGenerator.move(plan, sessionID: week[1].id, to: date(2026, 12, 25), shiftFollowing: true, runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(moved.weeks[1].sessions.map { weekday($0.date) }, [2, 6, 1])
        XCTAssertEqual(moved.weeks[2].sessions.map(\.date), plan.weeks[2].sessions.map(\.date), "next week starts as planned")
        // Monday's run to Saturday: no room left, so Saturday's long run goes to Sunday, the last day of the week.
        let (late, moves) = PlanGenerator.move(plan, sessionID: week[0].id, to: date(2026, 12, 26), shiftFollowing: true, runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(late.weeks[1].sessions.map { weekday($0.date) }, [4, 7, 1])
        XCTAssertEqual(moves.count, 2)
        // Wednesday's run to Sunday: Saturday has the long run before it, so nothing else moves.
        let (sunday, few) = PlanGenerator.move(plan, sessionID: week[1].id, to: date(2026, 12, 27), shiftFollowing: true, runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(sunday.weeks[1].sessions.map { weekday($0.date) }, [2, 7, 1])
        XCTAssertEqual(few.count, 1)
        XCTAssertEqual(sunday.weeks[2].sessions.map(\.date), plan.weeks[2].sessions.map(\.date))
    }

    func testCannotMoveBeforeTodayOrPastTheRace() {
        let (plan, runs, now) = setUp3()
        let monday = plan.weeks[1].sessions[0]
        let (moved, _) = PlanGenerator.move(plan, sessionID: monday.id, to: date(2026, 12, 1), shiftFollowing: true, runs: runs, now: now, calendar: calendar)
        XCTAssertTrue(moved.allSessions.allSatisfy { $0.date >= calendar.startOfDay(for: now) || plan.weeks[0].sessions.contains($0) })
        let race = plan.raceSession!
        XCTAssertNil(PlanGenerator.moveRange(for: race, in: plan, now: now, calendar: calendar))
        let range = PlanGenerator.moveRange(for: monday, in: plan, now: now, calendar: calendar)!
        XCTAssertLessThan(range.upperBound, race.date)
    }

    func testSkippedDayStaysFreeAfterTheWeeklyUpdate() {
        let (plan, runs, now) = setUp3()
        let wednesday = plan.weeks[1].sessions[1]
        let skipped = PlanGenerator.skip(plan, sessionID: wednesday.id, now: now, calendar: calendar)
        XCTAssertEqual(skipped.weeks[1].sessions.count, 2)
        let adapted = PlanGenerator.adapt(skipped, runs: runs, now: date(2026, 12, 21, hour: 8), calendar: calendar)
        XCTAssertEqual(adapted.weeks[1].sessions.map { weekday($0.date) }, [2, 7])
        XCTAssertEqual(adapted.weeks[2].sessions.count, 3)
    }

    func testOldPlansWithoutTheNewFieldsStillLoad() throws {
        let (plan, _, _) = setUp3()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = try JSONSerialization.jsonObject(with: encoder.encode(plan)) as! [String: Any]
        json.removeValue(forKey: "skippedDays")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let loaded = try decoder.decode(TrainingPlan.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(loaded.skippedDays)
        XCTAssertNil(loaded.allSessions.first?.movedFrom)
    }
}
