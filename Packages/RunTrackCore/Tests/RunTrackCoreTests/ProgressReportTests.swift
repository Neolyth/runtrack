import XCTest
@testable import RunTrackCore

final class ProgressReportTests: XCTestCase {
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

    func run(daysAgo: Double, km: Double, pace: Double, heart: Double? = nil) -> RunSummary {
        RunSummary(id: UUID(), startDate: now.addingTimeInterval(-daysAgo * 86_400), duration: km * pace, distanceMeters: km * 1000, averageHeartRate: heart)
    }

    /// Three 6 km runs a week for `weeks` weeks; `pace` and `heart` get the week (0 is the latest).
    func training(weeks: Int, km: Double = 6, pace: (Int) -> Double, heart: ((Int) -> Double)? = nil) -> [RunSummary] {
        (0..<weeks).flatMap { week in
            [1.0, 3, 5].map { run(daysAgo: Double(week) * 7 + $0, km: km, pace: pace(week), heart: heart?(week)) }
        }
    }

    func report(_ runs: [RunSummary], analyses: [UUID: RunAnalysis] = [:], anchor: (date: Date, vdot: Double)? = nil) -> ProgressReport {
        ProgressReport(runs: runs, analyses: analyses, anchor: anchor, now: now, calendar: calendar)
    }

    func testNoRuns() {
        let report = report([])
        XCTAssertEqual(report.verdict, .notEnough)
        XCTAssertTrue(report.raceTimes.isEmpty)
        XCTAssertTrue(report.insights().isEmpty)
        XCTAssertNil(report.load)
        XCTAssertNil(report.month.projected)
        XCTAssertNil(report.period(weeks: 12).previous)
    }

    func testAFewRunsGiveNoTrend() {
        let report = report(training(weeks: 2, pace: { _ in 330 }))
        XCTAssertEqual(report.verdict, .notEnough)
        XCTAssertFalse(report.hasForecast)
        XCTAssertNil(report.load)
    }

    func testGettingFasterIsSeenAndExtrapolated() throws {
        // 2 s per km faster every week, for 24 weeks.
        let report = report(training(weeks: 24, pace: { 300 + 2 * Double($0) }))
        XCTAssertEqual(report.verdict, .improving)
        let five = try XCTUnwrap(report.raceTimes.first { $0.distance == .fiveK })
        XCTAssertLessThan(five.today, try XCTUnwrap(five.before))
        XCTAssertLessThan(try XCTUnwrap(five.ahead), five.today)
        XCTAssertTrue(report.insights().contains { $0.topic == .raceTime && $0.isGood })
        // Gains flatten: twice the time gives less than twice the gain.
        let today = try XCTUnwrap(report.fitness.last?.value)
        let eight = try XCTUnwrap(report.forecastFitness(weeks: 8)) - today
        let sixteen = try XCTUnwrap(report.forecastFitness(weeks: 16)) - today
        XCTAssertGreaterThan(sixteen, eight)
        XCTAssertLessThan(sixteen, 2 * eight)
        XCTAssertLessThanOrEqual(eight, 8.0 / 3)
    }

    func testSteadyRunnerGetsNoForecast() {
        let report = report(training(weeks: 24, pace: { _ in 330 }))
        XCTAssertEqual(report.verdict, .steady)
        XCTAssertFalse(report.hasForecast)
        XCTAssertNil(report.raceTimes.first?.ahead)
    }

    func testGettingSlower() {
        let report = report(training(weeks: 24, pace: { 360 - 2 * Double($0) }))
        XCTAssertEqual(report.verdict, .easing)
        XCTAssertFalse(report.hasForecast)
        XCTAssertTrue(report.insights().contains { $0.topic == .raceTime && !$0.isGood })
    }

    func testRaceTimesNeedLongRuns() {
        XCTAssertEqual(report(training(weeks: 8, km: 4, pace: { _ in 330 })).raceTimes.map(\.distance), [.fiveK])
        XCTAssertEqual(report(training(weeks: 8, km: 11, pace: { _ in 330 })).raceTimes.map(\.distance), [.fiveK, .tenK, .half])
    }

    func testSamePaceAtLowerHeartRateIsProgress() throws {
        let report = report(training(weeks: 20, pace: { _ in 340 }, heart: { 145 + Double($0) }))
        XCTAssertGreaterThan(try XCTUnwrap(report.heartPaceGain), 10)
        XCTAssertEqual(report.verdict, .improving)
        XCTAssertTrue(report.insights().contains { $0.topic == .heart && $0.isGood })
    }

    func testHeartPaceIgnoresHowHardTheRunsWere() throws {
        // Speed exactly follows the heart rate above resting: no progress, just harder runs lately.
        let report = report(training(weeks: 20, pace: { $0 < 6 ? 340 * 90 / 100 : 340 }, heart: { $0 < 6 ? 160 : 150 }))
        XCTAssertEqual(try XCTUnwrap(report.heartPaceGain), 0, accuracy: 0.5)
    }

    func testAnchorScalesToThePlan() throws {
        let runs = training(weeks: 20, pace: { _ in 330 })
        let anchored = report(runs, anchor: (now.addingTimeInterval(-14 * 86_400), 42))
        XCTAssertEqual(try XCTUnwrap(anchored.fitness.last?.value), 42, accuracy: 0.01)
        // One hard run since then is not lifted by the same share.
        let fast = run(daysAgo: 0.5, km: 5, pace: 240)
        let level = try XCTUnwrap(report(runs + [fast], anchor: (now.addingTimeInterval(-14 * 86_400), 42)).fitness.last?.value)
        XCTAssertEqual(level, try XCTUnwrap(VDOT.from(meters: 5000, seconds: 1200)) * 1.04, accuracy: 0.01)
    }

    func testAFastStretchInsideALongRunCounts() throws {
        let runs = training(weeks: 10, km: 10, pace: { _ in 360 })
        var analysis = RunAnalysis.empty(runID: runs[0].id, date: runs[0].startDate)
        analysis.hasTrack = true
        analysis.best[EffortDistance.k5.rawValue] = Effort(startMeters: 2000, meters: 5000, seconds: 1500, flatSeconds: 1500)
        let plain = try XCTUnwrap(report(runs).fitness.last?.value)
        XCTAssertGreaterThan(try XCTUnwrap(report(runs, analyses: [runs[0].id: analysis]).fitness.last?.value), plain + 2)
    }

    func testMonthAndYearProjection() throws {
        // 18 km a week since 1 October 2025 or so.
        let report = report(training(weeks: 63, pace: { _ in 330 }))
        // 16 December, 20:00: 15 days and 4 hours to go at 72 km per 28 days.
        XCTAssertEqual(try XCTUnwrap(report.month.projected), report.month.soFar + 72_000 / 28 * (15 + 4.0 / 24), accuracy: 1)
        XCTAssertEqual(report.monthDays.count, 16)
        XCTAssertEqual(report.monthDays.last ?? 0, report.month.soFar / 1000, accuracy: 0.001)
        XCTAssertEqual(report.previousMonthDays.count, 30)
        XCTAssertEqual(report.previousMonthDays.last ?? 0, (report.month.previousTotal ?? 0) / 1000, accuracy: 0.001)
        XCTAssertLessThan(try XCTUnwrap(report.month.previousAtThisPoint), try XCTUnwrap(report.month.previousTotal))
        // Runs start in October 2025, so 2025 is not a whole year to compare with.
        XCTAssertNil(report.year.previousTotal)
        XCTAssertGreaterThan(try XCTUnwrap(report.year.projected), report.year.soFar)
    }

    func testLoadJumpWarns() throws {
        var runs = training(weeks: 10, pace: { _ in 330 })
        XCTAssertEqual(try XCTUnwrap(report(runs).load).level, .steady)
        runs.append(run(daysAgo: 0.5, km: 14, pace: 340))
        let load = try XCTUnwrap(report(runs).load)
        XCTAssertEqual(load.ratio, 32.0 / 18, accuracy: 0.001)
        XCTAssertEqual(load.level, .jump)
        XCTAssertEqual(report(runs).insights().first?.topic, .load)
    }

    func testPeriodsCompareTheSameLength() throws {
        let report = report(training(weeks: 30, km: 6, pace: { _ in 330 }))
        let period = report.period(weeks: 12)
        XCTAssertEqual(period.current.runCount, try XCTUnwrap(period.previous).runCount)
        XCTAssertNil(report.period(weeks: 26).previous)
    }

    func testDueRecord() {
        let report = report(training(weeks: 10, pace: { _ in 300 }))
        XCTAssertTrue(report.insights(best: [.fiveK: 1600]).contains { $0.topic == .tryRecord })
        XCTAssertFalse(report.insights(best: [.fiveK: 1200]).contains { $0.topic == .tryRecord })
    }

    func testRaceDayRange() throws {
        let report = report(training(weeks: 24, km: 11, pace: { 300 + 2 * Double($0) }))
        var goal = TrainingGoal(distance: .half, raceDate: now.addingTimeInterval(70 * 86_400))
        let range = try XCTUnwrap(report.raceDay(for: goal))
        XCTAssertLessThan(range.fast, range.slow)
        goal.raceDate = now.addingTimeInterval(-86_400)
        XCTAssertNil(report.raceDay(for: goal))
    }
}
