import XCTest
@testable import RunTrackCore

final class SocialTests: XCTestCase {
    let calendar: Calendar = {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return c
    }()

    func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 18) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func run(_ date: Date, km: Double, minutes: Double = 30) -> RunSummary {
        RunSummary(id: UUID(), startDate: date, duration: minutes * 60, distanceMeters: km * 1000)
    }

    // MARK: Friend codes

    func testMadeCodesUseOnlyClearCharacters() {
        for _ in 0..<50 {
            let code = FriendCode.make()
            XCTAssertEqual(code.count, 8)
            XCTAssertTrue(code.allSatisfy(FriendCode.alphabet.contains))
            XCTAssertFalse(code.contains("O") || code.contains("0") || code.contains("I") || code.contains("1"))
        }
    }

    func testDisplayAddsDash() {
        XCTAssertEqual(FriendCode.display("K7PQ2MXD"), "K7PQ-2MXD")
    }

    func testParseAcceptsTypedCodes() {
        XCTAssertEqual(FriendCode.parse("K7PQ-2MXD"), "K7PQ2MXD")
        XCTAssertEqual(FriendCode.parse(" k7pq 2mxd "), "K7PQ2MXD")
        XCTAssertNil(FriendCode.parse("K7PQ-2MX"))
        XCTAssertNil(FriendCode.parse("K7PQ-2MXO")) // O is not used
    }

    func testParseFindsCodeInInviteLinkAndMessage() {
        XCTAssertEqual(FriendCode.parse(url: FriendCode.inviteURL(for: "K7PQ2MXD")), "K7PQ2MXD")
        XCTAssertEqual(FriendCode.parse("Follow my runs on RunTrack: runtrack://follow/K7PQ2MXD (code K7PQ-2MXD)"), "K7PQ2MXD")
        XCTAssertEqual(FriendCode.parse("My code is K7PQ-2MXD, see you!"), "K7PQ2MXD")
        XCTAssertNil(FriendCode.parse(url: URL(string: "https://example.com/follow/K7PQ2MXD")!))
    }

    // MARK: Polyline

    func testPolylineRoundTrip() {
        let points = [GeoPoint(latitude: 38.5, longitude: -120.2), GeoPoint(latitude: 40.7, longitude: -120.95), GeoPoint(latitude: 43.252, longitude: -126.453)]
        // Google's documented example.
        XCTAssertEqual(Polyline.encode(points), "_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        let decoded = Polyline.decode(Polyline.encode(points))
        XCTAssertEqual(decoded.count, 3)
        for (a, b) in zip(points, decoded) {
            XCTAssertEqual(a.latitude, b.latitude, accuracy: 1e-5)
            XCTAssertEqual(a.longitude, b.longitude, accuracy: 1e-5)
        }
        XCTAssertEqual(Polyline.decode(""), [])
    }

    func testSimplifyKeepsCornersAndDropsStraightPoints() {
        let start = GeoPoint(latitude: 52.5, longitude: 13.4)
        // 1 km east in 10 m steps, then 1 km north.
        var points = (0...100).map { start.moved(meters: Double($0) * 10, bearing: 90) }
        let corner = points.last!
        points += (1...100).map { corner.moved(meters: Double($0) * 10, bearing: 0) }
        let simple = Polyline.simplify(points)
        XCTAssertEqual(simple.count, 3)
        XCTAssertEqual(simple[1], corner)
        // A wiggly track is cut down to the limit.
        let wiggly = (0..<2000).map { start.moved(meters: Double($0) * 5, bearing: 90).moved(meters: $0 % 2 == 0 ? 30 : 0, bearing: 0) }
        XCTAssertLessThanOrEqual(Polyline.simplify(wiggly, maxPoints: 300).count, 300)
    }

    func testTrimEndsCutsBothEnds() {
        let start = GeoPoint(latitude: 52.5, longitude: 13.4)
        let points = (0...300).map { start.moved(meters: Double($0) * 10, bearing: 90) } // 3 km
        let trimmed = Polyline.trimEnds(points, meters: 200)
        XCTAssertEqual(trimmed.first!.distance(to: start), 200, accuracy: 11)
        XCTAssertEqual(trimmed.last!.distance(to: points.last!), 200, accuracy: 11)
        XCTAssertEqual(Polyline.trimEnds(Array(points.prefix(40)), meters: 200), []) // too short to hide anything
    }

    // MARK: Profiles and standings

    func testProfileFromRuns() {
        let now = date(2026, 12, 17) // Thursday
        let runs = [run(date(2026, 12, 15), km: 5.04), run(date(2026, 12, 16), km: 3), run(date(2026, 12, 8), km: 10)]
        let profile = SocialStats.profile(code: "K7PQ2MXD", name: "Max", runs: runs, goal: nil, now: now, calendar: calendar)
        XCTAssertEqual(profile.weeklyKilometers.count, SocialStats.weeks)
        XCTAssertEqual(profile.weeklyKilometers.last, 8)
        XCTAssertEqual(profile.weeklyKilometers[SocialStats.weeks - 2], 10)
        XCTAssertEqual(profile.streakWeeks, 2)
        XCTAssertEqual(profile.weekStart, date(2026, 12, 14, hour: 0))
        XCTAssertEqual(profile.initial, "M")
    }

    func testStaleProfileWeeksMoveAlong() {
        let profile = FriendProfile(code: "K7PQ2MXD", name: "Max", weeklyKilometers: [1, 2, 3], weekStart: date(2026, 12, 7, hour: 0), streakWeeks: 3, updatedAt: date(2026, 12, 9))
        // Two weeks later: the last known week is now two weeks back.
        let weeks = profile.weeks(endingAt: date(2026, 12, 23), count: 4, calendar: calendar)
        XCTAssertEqual(weeks.map { $0.distanceMeters / 1000 }, [2, 3, 0, 0])
        XCTAssertEqual(weeks.last?.weekStart, date(2026, 12, 21, hour: 0))
        // Same week: lined up as is.
        XCTAssertEqual(profile.weeks(endingAt: date(2026, 12, 10), count: 4, calendar: calendar).map { $0.distanceMeters / 1000 }, [0, 1, 2, 3])
    }

    func testStandingsUseThisWeeksRuns() {
        let now = date(2026, 12, 17)
        let friend = FriendProfile(code: "AAAA2222", name: "Max", weeklyKilometers: [], weekStart: now, streakWeeks: 0, updatedAt: now)
        let other = FriendProfile(code: "BBBB3333", name: "Lea", weeklyKilometers: [], weekStart: now, streakWeeks: 0, updatedAt: now)
        let friendRuns = [
            SharedRun(id: "a", ownerCode: "AAAA2222", startDate: date(2026, 12, 15), duration: 1800, distanceMeters: 6000),
            SharedRun(id: "b", ownerCode: "AAAA2222", startDate: date(2026, 12, 16), duration: 1800, distanceMeters: 4000),
            SharedRun(id: "c", ownerCode: "AAAA2222", startDate: date(2026, 12, 10), duration: 1800, distanceMeters: 20000), // last week
        ]
        let rows = SocialStats.standings(me: ("CCCC4444", "Charles"), myRuns: [run(date(2026, 12, 14), km: 8)], friends: [friend, other], friendRuns: friendRuns, now: now, calendar: calendar)
        XCTAssertEqual(rows.map(\.name), ["Max", "Charles", "Lea"])
        XCTAssertEqual(rows[0].distanceMeters, 10000)
        XCTAssertEqual(rows[0].runCount, 2)
        XCTAssertTrue(rows[1].isMe)
    }

    func testRunsToShareAreRecentAndReal() {
        let now = date(2026, 12, 17)
        let runs = [run(date(2026, 12, 16), km: 5), run(date(2026, 12, 16), km: 0.05), run(date(2026, 10, 1), km: 10)]
        XCTAssertEqual(SocialStats.runsToShare(runs, now: now).count, 1)
    }

    func testSharedRunFromHealthRun() {
        let health = run(date(2026, 12, 16), km: 5)
        let start = GeoPoint(latitude: 52.5, longitude: 13.4)
        let track = (0...500).map { start.moved(meters: Double($0) * 10, bearing: 90) }
        let shared = SharedRun.from(health, ownerCode: "K7PQ2MXD", track: track, trimEndsMeters: 200)
        XCTAssertEqual(shared.id, SharedRun.id(for: health.id))
        XCTAssertEqual(shared.track.count, 2) // a straight line needs only its ends
        XCTAssertEqual(shared.track[0].distance(to: start), 200, accuracy: 11)
        XCTAssertEqual(shared.distanceMeters, 5000)
    }
}
