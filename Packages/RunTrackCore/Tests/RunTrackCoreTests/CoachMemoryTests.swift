import XCTest
@testable import RunTrackCore

/// What the runner told the coach explains dips, and the chat keeps the notes up to date.
final class CoachMemoryTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    /// Wednesday, 16 December 2026, 20:00.
    var now: Date { date(12, 16, hour: 20) }

    func date(_ m: Int, _ d: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: m, day: d, hour: hour))!
    }

    func run(_ daysAgo: Int, km: Double = 8, pace: Double = 330, heart: Double? = 150) -> RunSummary {
        RunSummary(id: UUID(), startDate: now.addingTimeInterval(Double(-daysAgo) * 86_400), duration: km * pace, distanceMeters: km * 1000, averageHeartRate: heart)
    }

    var cold: CoachNote { CoachNote(kind: .illness, text: "Cold", from: date(12, 1), until: date(12, 9), notedAt: date(12, 3)) }

    func knowledge(_ notes: [CoachNote]) -> CoachKnowledge { CoachKnowledge(weeks: [], notes: notes, runs: [], now: now, calendar: calendar) }

    func testWhenANoteCounts() {
        let known = knowledge([cold])
        XCTAssertTrue(known.wasUnwell(at: date(12, 9, hour: 23)))
        XCTAssertFalse(known.wasUnwell(at: date(12, 10, hour: 1)))
        XCTAssertFalse(known.wasUnwell(at: date(11, 30, hour: 23)))
        // Without an end, a cold does not explain runs for ever.
        var open = cold
        open.until = nil
        XCTAssertTrue(knowledge([open]).wasUnwell(at: date(12, 14)))
        XCTAssertFalse(knowledge([open]).wasUnwell(at: date(12, 16)))
        // What the runner likes explains nothing.
        XCTAssertNil(knowledge([CoachNote(kind: .preference, text: "Likes hills", notedAt: now)]).reason(from: date(1, 1), to: now))
        XCTAssertEqual(cold.sentencePart(calendar: calendar), "Cold (1 December to 9 December)")
    }

    func testADipIsExplained() throws {
        // Three runs a week, then hardly any for two weeks.
        let runs = (2..<20).flatMap { week in [1, 3, 5].map { run(week * 7 + $0) } } + [run(1)]
        let blind = ProgressReport(runs: runs, now: now, calendar: calendar)
        XCTAssertEqual(blind.insights().first { $0.topic == .distance }?.isGood, false)
        XCTAssertNil(blind.loadNote)
        let report = ProgressReport(runs: runs, knowledge: knowledge([cold]), now: now, calendar: calendar)
        let distance = try XCTUnwrap(report.insights().first { $0.topic == .distance })
        XCTAssertTrue(distance.isGood)
        XCTAssertTrue(distance.text.contains("Cold (1 December to 9 December)"), distance.text)
        XCTAssertEqual(report.load?.level, .lighter)
        XCTAssertTrue(try XCTUnwrap(report.loadNote).contains("Cold"))
    }

    func testARunWhileIllIsNoTestOfSpeed() {
        let best = run(60, pace: 290), sick = run(12, pace: 340)
        XCTAssertTrue(SpeedEvidence.isTest(sick, against: best, knowledge: .none))
        XCTAssertFalse(SpeedEvidence.isTest(sick, against: best, knowledge: knowledge([cold])))
    }

    func testThePlanKnowsWhyAWeekWasLight() throws {
        let start = date(11, 30, hour: 8)
        let history = (0..<12).flatMap { week in [1, 3, 5].map { run(17 + week * 7 + $0) } }
        let plan = PlanGenerator.makePlan(goal: TrainingGoal(distance: .half, raceDate: calendar.date(byAdding: .month, value: 5, to: start)!), runs: history, now: start, calendar: calendar)
        let adapted = PlanGenerator.adapt(plan, notes: [cold], runs: history, now: date(12, 7, hour: 8), calendar: calendar)
        XCTAssertTrue(adapted.adjustments.contains { $0.text.contains("Cold") }, "\(adapted.adjustments.map(\.text))")
    }

    func testMissedKeySessionIsNotSqueezedInWhileIll() throws {
        func session(_ day: Int, _ kind: SessionKind) -> PlannedSession {
            PlannedSession(date: date(12, day), kind: kind, title: "\(kind)", summary: "", purpose: "", distanceKm: 6, steps: [])
        }
        var plan = PlanGenerator.makePlan(goal: TrainingGoal(distance: .fiveK, raceDate: date(12, 30)), runs: [], now: date(12, 14), calendar: calendar)
        plan.weeks[0].sessions = [session(15, .tempo), session(18, .easy)]
        XCTAssertFalse(PlanGenerator.rescheduleMissed(plan, runs: [], now: now, calendar: calendar).notes.isEmpty)
        let ill = CoachNote(kind: .illness, text: "Flu", from: date(12, 14), notedAt: now)
        XCTAssertTrue(PlanGenerator.rescheduleMissed(plan, notes: [ill], runs: [], now: now, calendar: calendar).notes.isEmpty)
    }

    func testTheCoachReadsItsNotes() {
        let notes = [cold, CoachNote(kind: .preference, text: "Likes hills", notedAt: now)]
        let context = Coach.context(plan: nil, notes: notes, runs: [], now: now, calendar: calendar)
        XCTAssertTrue(context.contains("1. [illness from 2026-12-01 until 2026-12-09] Cold"), context)
        XCTAssertTrue(context.contains("2. [preference] Likes hills"), context)
    }

    func testNotesFromTheChat() throws {
        var open = cold
        open.until = nil
        let hills = CoachNote(kind: .preference, text: "Likes hills", notedAt: date(12, 1))
        let json = """
        {"answer": "Good that you are back.", "forget": [2, 9], "remember": [
          {"kind": "illness", "text": "Cold", "from": "2026-12-01", "until": "2026-12-09", "replaces": 1},
          {"kind": "pause", "text": "Skiing holiday", "from": "2026-12-27", "until": "", "replaces": 0},
          {"kind": "fact", "text": " ", "from": "", "until": "", "replaces": 0}]}
        """
        let reply = try Coach.parseChat(json, notes: [open, hills], now: now, calendar: calendar)
        XCTAssertEqual(reply.answer, "Good that you are back.")
        XCTAssertEqual(reply.notes.map(\.text), ["Cold", "Skiing holiday"])
        XCTAssertEqual(reply.notes[0].id, open.id)
        XCTAssertEqual(reply.notes[0].until, date(12, 9))
        XCTAssertEqual(reply.notes[1].from, date(12, 27))
        XCTAssertNil(reply.notes[1].until)
        XCTAssertEqual(reply.noted.count, 2)
        // The same thing said twice is noted once.
        let again = try Coach.parseChat(#"{"answer":"Yes.","forget":[],"remember":[{"kind":"pause","text":"Skiing holiday","from":"2026-12-27","until":"","replaces":0}]}"#,
                                        notes: reply.notes, now: now, calendar: calendar)
        XCTAssertEqual(again.notes, reply.notes)
        XCTAssertTrue(again.noted.isEmpty)
        // Plain words still count as an answer, a cut-off one does not.
        XCTAssertEqual(try Coach.parseChat("Run easy today.", notes: [hills], now: now, calendar: calendar).notes, [hills])
        XCTAssertThrowsError(try Coach.parseChat(#"{"answer": "Run ea"#, notes: [], now: now, calendar: calendar))
        XCTAssertTrue(JSONSerialization.isValidJSONObject(Coach.chatSchema))
    }

    func testMonthReviewKnowsTheReason() {
        let runs = (0..<4).map { run(1 + $0 * 4) } + (0..<12).map { run(18 + $0 * 2) }
        let recap = MonthReview.recap(month: date(12, 1), runs: runs, plan: nil, notes: [cold], now: now, calendar: calendar)
        XCTAssertTrue(MonthReview.offlineText(for: recap).contains("Cold"))
        XCTAssertTrue(MonthReview.coachRequest(for: recap).contains("Cold"))
    }
}
