import Foundation
import RunTrackCore

/// Made-up friends for demo mode and screenshots.
enum DemoSocial {
    struct Snapshot {
        var me: FriendProfile
        var friends: [FriendProfile]
        var feed: [SharedRun]
        var myRuns: [SharedRun]
        var kudos: [String: [SocialService.Kudos]]
        var followers: [SocialService.Follower]
        var routes: [SocialService.FriendRoute]
    }

    static let myCode = "K7PQ2MXD"
    static let maxCode = "H3TW9RAE"
    static let lenaCode = "B8NZ4KQS"

    static func make(now: Date) -> Snapshot {
        let calendar = Calendar.current
        let myHealthRuns = DemoData.runs(now: now)
        let me = SocialStats.profile(code: myCode, name: "Charles", runs: myHealthRuns, goal: String(localized: "City Half Marathon"), now: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let maxProfile = FriendProfile(code: maxCode, name: "Max", weeklyKilometers: [14, 17, 12, 19, 21, 0, 18, 23, 25, 22, 27, 16.4],
                                weekStart: weekStart, streakWeeks: 6, goal: String(localized: "10K"), updatedAt: now.addingTimeInterval(-3_600))
        let lena = FriendProfile(code: lenaCode, name: "Lena", weeklyKilometers: [8, 10, 9, 11, 0, 12, 13, 10, 14, 15, 12, 5.2],
                                 weekStart: weekStart, streakWeeks: 6, updatedAt: now.addingTimeInterval(-86_400))

        func run(_ owner: String, hoursAgo: Double, km: Double, pace: Double, heartRate: Double?, seed: Double) -> SharedRun {
            let start = now.addingTimeInterval(-hoursAgo * 3_600)
            let track = DemoData.route(distanceMeters: km * 1000, duration: km * pace, start: start).enumerated().map { i, location in
                // Turn and squash the demo loop a little so each run looks different.
                let p = GeoPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude)
                return p.moved(meters: 120 * sin(Double(i) / 40 + seed), bearing: 40 * seed)
            }
            return SharedRun(id: "run-demo-\(owner)-\(Int(hoursAgo))", ownerCode: owner, startDate: start, duration: km * pace,
                             distanceMeters: km * 1000, averageHeartRate: heartRate, track: Polyline.simplify(track))
        }

        var feed = [
            run(maxCode, hoursAgo: 3, km: 7.4, pace: 301, heartRate: 168, seed: 1),
            run(lenaCode, hoursAgo: 20, km: 5.2, pace: 362, heartRate: nil, seed: 2),
            run(maxCode, hoursAgo: 49, km: 9.0, pace: 315, heartRate: 161, seed: 3),
            run(maxCode, hoursAgo: 98, km: 5.1, pace: 292, heartRate: 171, seed: 4),
            run(lenaCode, hoursAgo: 120, km: 6.0, pace: 355, heartRate: 149, seed: 5),
        ]
        // Their profiles' "this week" matches the runs they shared this week.
        func thisWeek(_ code: String) -> Double {
            let week = calendar.dateInterval(of: .weekOfYear, for: now)
            let meters = feed.filter { $0.ownerCode == code && week?.contains($0.startDate) == true }.reduce(0) { $0 + $1.distanceMeters }
            return (meters / 100).rounded() / 10
        }
        var friends = [maxProfile, lena]
        for i in friends.indices { friends[i].weeklyKilometers[friends[i].weeklyKilometers.count - 1] = thisWeek(friends[i].code) }
        feed.sort { $0.startDate > $1.startDate }
        let mine = SocialStats.runsToShare(myHealthRuns, now: now).prefix(6).map { r in
            SharedRun.from(r, ownerCode: myCode, track: DemoData.route(distanceMeters: r.distanceMeters, duration: r.duration, start: r.startDate)
                .map { GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) })
        }
        var kudos: [String: [SocialService.Kudos]] = [
            feed[0].id: [SocialService.Kudos(giver: lenaCode, giverName: "Lena")],
            feed[1].id: [SocialService.Kudos(giver: myCode, giverName: "Charles"), SocialService.Kudos(giver: maxCode, giverName: "Max")],
            feed[2].id: [SocialService.Kudos(giver: myCode, giverName: "Charles")],
        ]
        if let first = mine.first {
            kudos[first.id] = [SocialService.Kudos(giver: maxCode, giverName: "Max"), SocialService.Kudos(giver: lenaCode, giverName: "Lena")]
        }
        var routes: [SocialService.FriendRoute] = []
        if var route = DemoRoutes.saved.last {
            route.id = UUID(uuidString: "00000000-0000-0000-0000-00000000fade") ?? UUID()
            route.name = String(localized: "Riverside loop")
            routes.append(SocialService.FriendRoute(ownerCode: maxCode, route: route, sharedAt: now.addingTimeInterval(-2 * 86_400)))
        }
        return Snapshot(
            me: me, friends: friends, feed: feed, myRuns: Array(mine), kudos: kudos,
            followers: [SocialService.Follower(code: maxCode, name: "Max"), SocialService.Follower(code: lenaCode, name: "Lena")],
            routes: routes
        )
    }
}
