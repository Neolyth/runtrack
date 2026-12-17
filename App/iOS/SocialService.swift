import CloudKit
import CoreLocation
import Foundation
import RunTrackCore

/// Following other runners and sharing runs and routes with them, through the app's public
/// iCloud database. Everyone is known by a friend code; whoever has the code can follow.
/// Records can be read by anyone with the app but only changed by the person who made them.
/// Record types and fields are defined in cloudkit/schema.ckdb.
@MainActor
final class SocialService: ObservableObject {
    struct Kudos: Equatable, Identifiable {
        var giver: String
        var giverName: String
        var id: String { giver }
    }

    struct Follower: Equatable, Identifiable {
        var code: String
        var name: String
        var id: String { code }
    }

    /// A route someone shared with the people who follow them.
    struct FriendRoute: Identifiable {
        var ownerCode: String
        var route: Route
        var sharedAt: Date
        var id: UUID { route.id }
    }

    /// The runner's own profile. Nil until they start sharing.
    @Published private(set) var me: FriendProfile?
    @Published private(set) var friends: [FriendProfile] = []
    /// Runs of the people the runner follows, newest first.
    @Published private(set) var feed: [SharedRun] = []
    /// The runner's own shared runs, newest first, to show the kudos they got.
    @Published private(set) var myRuns: [SharedRun] = []
    /// Who gave kudos, by run id.
    @Published private(set) var kudos: [String: [Kudos]] = [:]
    @Published private(set) var followers: [Follower] = []
    @Published private(set) var friendRoutes: [FriendRoute] = []
    @Published private(set) var mySharedRouteIDs: Set<UUID> = []
    @Published private(set) var isWorking = false
    @Published var lastError: String?
    /// A friend code from an invite link, waiting for the runner to confirm.
    @Published var pendingInvite: String?

    /// Whether this build can use iCloud at all (the TestFlight workflow turns it off until
    /// the container is set up) or shows made-up friends for screenshots.
    static var isAvailable: Bool {
        AppMode.isDemo || (Bundle.main.object(forInfoDictionaryKey: "SocialEnabled") as? String ?? "NO") == "YES"
    }

    static let containerID = "iCloud.com.neolyth.runtrack"

    private let defaults = UserDefaults.standard
    private var followedCodes: [String] {
        get { defaults.stringArray(forKey: "social.following") ?? [] }
        set { defaults.set(newValue, forKey: "social.following") }
    }
    /// Runs already shared with the current map settings.
    private var sharedRunIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: "social.sharedRuns") ?? []) }
        set { defaults.set(Array(newValue), forKey: "social.sharedRuns") }
    }
    var shareMaps: Bool {
        get { defaults.object(forKey: "social.shareMaps") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "social.shareMaps"); sharedRunIDs = []; objectWillChange.send() }
    }
    var hideMapEnds: Bool {
        get { defaults.bool(forKey: "social.hideMapEnds") }
        set { defaults.set(newValue, forKey: "social.hideMapEnds"); sharedRunIDs = []; objectWillChange.send() }
    }

    private lazy var container = CKContainer(identifier: Self.containerID)
    private var database: CKDatabase { container.publicCloudDatabase }
    private let isDemo: Bool
    private var lastSync: Date?

    private let cacheURL: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("friends.json")
    }()

    private struct Cache: Codable {
        var me: FriendProfile?
        var friends: [FriendProfile]
        var feed: [SharedRun]
    }

    init(demo: Bool = false) {
        isDemo = demo
        if demo {
            guard AppMode.screen != "friends-intro" else { return }
            let data = DemoSocial.make(now: Date())
            me = data.me
            friends = data.friends
            feed = data.feed
            myRuns = data.myRuns
            kudos = data.kudos
            followers = data.followers
            friendRoutes = data.routes
            return
        }
        if let data = try? Data(contentsOf: cacheURL), let cache = try? JSONDecoder().decode(Cache.self, from: data) {
            me = cache.me
            friends = cache.friends
            feed = cache.feed
        }
    }

    var isSetUp: Bool { me != nil }

    // MARK: Starting and stopping

    /// Starts sharing under `name`. On a new iPhone, or after reinstalling, the runner gets
    /// their old code and the people they followed back.
    func start(name: String, runs: [RunSummary], goal: String?, health: HealthService) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isDemo, Self.isAvailable else { return }
        await work {
            try await self.checkAccount()
            let userID = try await self.container.userRecordID()
            let mine = try await self.query("Profile", NSPredicate(format: "creatorUserRecordID == %@", CKRecord.Reference(recordID: userID, action: .none)), limit: 1)
            var code = mine.first?["code"] as? String
            if code == nil {
                code = try await self.claimNewCode()
            }
            guard let code else { return }
            self.me = SocialStats.profile(code: code, name: name, runs: runs, goal: goal, now: Date())
            let follows = try await self.query("Follow", NSPredicate(format: "follower == %@", code))
            self.followedCodes = Array(Set(self.followedCodes + follows.compactMap { $0["followee"] as? String }))
            self.sharedRunIDs = []
        }
        if let invite = pendingInvite, me != nil {
            pendingInvite = nil
            await follow(code: invite)
        }
        await sync(runs: runs, goal: goal, health: health, force: true)
    }

    /// Deletes everything the runner shared and forgets their code.
    func stopSharing() async {
        guard let code = me?.code, !isDemo else { return }
        await work {
            var ids: [CKRecord.ID] = [CKRecord.ID(recordName: "profile-\(code)")]
            for (type, field) in [("Run", "owner"), ("Follow", "follower"), ("SharedRoute", "owner"), ("Kudos", "giver")] {
                ids += try await self.query(type, NSPredicate(format: "%K == %@", field, code), limit: 400).map(\.recordID)
            }
            for chunk in stride(from: 0, to: ids.count, by: 200) {
                _ = try await self.database.modifyRecords(saving: [], deleting: Array(ids[chunk..<min(chunk + 200, ids.count)]), savePolicy: .allKeys, atomically: false)
            }
            self.me = nil
            self.friends = []
            self.feed = []
            self.myRuns = []
            self.kudos = [:]
            self.followers = []
            self.friendRoutes = []
            self.mySharedRouteIDs = []
            self.followedCodes = []
            self.sharedRunIDs = []
            self.saveCache()
        }
    }

    func rename(to name: String) async {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var profile = me, !name.isEmpty, name != profile.name else { return }
        profile.name = name
        me = profile
        await work { try await self.saveProfile(profile) }
    }

    // MARK: Keeping up to date

    /// Shares the runner's new runs and profile, then loads what friends shared.
    /// Called when runs change and when the app comes to the front; skips if it ran
    /// less than a minute ago.
    func sync(runs: [RunSummary], goal: String?, health: HealthService, force: Bool = false) async {
        guard let current = me, !isDemo, Self.isAvailable else { return }
        if !force, let lastSync, Date().timeIntervalSince(lastSync) < 60 { return }
        lastSync = Date()
        await work {
            let profile = SocialStats.profile(code: current.code, name: current.name, runs: runs, goal: goal, now: Date())
            self.me = profile
            try await self.saveProfile(profile)
            try await self.shareNewRuns(runs, code: profile.code, health: health)
            try await self.loadFriends()
        }
    }

    /// Loads what friends shared, without sharing anything.
    func refresh() async {
        guard me != nil, !isDemo else { return }
        await work { try await self.loadFriends() }
    }

    // MARK: Following

    func isFollowing(_ code: String) -> Bool { followedCodes.contains(code) }

    /// Follows the runner with this code. Returns false (with `lastError` set) when it fails.
    @discardableResult
    func follow(code: String) async -> Bool {
        guard let me else {
            pendingInvite = code
            return false
        }
        guard code != me.code else {
            lastError = String(localized: "That's your own code. Send it to someone so they can follow you.")
            return false
        }
        if isDemo { return true }
        var ok = false
        await work {
            let results = try await self.database.records(for: [CKRecord.ID(recordName: "profile-\(code)")])
            guard let result = results.values.first, let record = try? result.get(), let profile = Self.profile(from: record) else {
                throw SocialError(String(localized: "No runner has the code \(FriendCode.display(code)). Check it and try again."))
            }
            let follow = CKRecord(recordType: "Follow", recordID: CKRecord.ID(recordName: "follow-\(me.code)-\(code)"))
            follow["follower"] = me.code
            follow["followerName"] = me.name
            follow["followee"] = code
            try await self.save([follow])
            if !self.followedCodes.contains(code) { self.followedCodes.append(code) }
            if !self.friends.contains(where: { $0.code == code }) { self.friends.append(profile) }
            ok = true
            try await self.loadFriends()
        }
        return ok
    }

    func unfollow(code: String) async {
        guard let me, !isDemo else { return }
        await work {
            _ = try? await self.database.deleteRecord(withID: CKRecord.ID(recordName: "follow-\(me.code)-\(code)"))
            self.followedCodes.removeAll { $0 == code }
            self.friends.removeAll { $0.code == code }
            self.feed.removeAll { $0.ownerCode == code }
            self.friendRoutes.removeAll { $0.ownerCode == code }
            self.saveCache()
        }
    }

    func profile(for code: String) -> FriendProfile? {
        code == me?.code ? me : friends.first { $0.code == code }
    }

    // MARK: Kudos

    func hasGivenKudos(_ run: SharedRun) -> Bool {
        guard let code = me?.code else { return false }
        return kudos[run.id]?.contains { $0.giver == code } ?? false
    }

    func toggleKudos(_ run: SharedRun) async {
        guard let me else { return }
        let id = CKRecord.ID(recordName: "kudos-\(run.id)-\(me.code)")
        if hasGivenKudos(run) {
            kudos[run.id]?.removeAll { $0.giver == me.code }
            if !isDemo { await work { _ = try await self.database.deleteRecord(withID: id) } }
        } else {
            kudos[run.id, default: []].append(Kudos(giver: me.code, giverName: me.name))
            if !isDemo {
                let record = CKRecord(recordType: "Kudos", recordID: id)
                record["run"] = run.id
                record["giver"] = me.code
                record["giverName"] = me.name
                await work { try await self.save([record]) }
            }
        }
    }

    // MARK: Routes

    func isShared(_ route: Route) -> Bool { mySharedRouteIDs.contains(route.id) }

    func share(_ route: Route) async {
        guard let me else { return }
        mySharedRouteIDs.insert(route.id)
        if isDemo { return }
        await work {
            let data = try JSONEncoder().encode(route)
            guard data.count < 900_000 else {
                self.mySharedRouteIDs.remove(route.id)
                throw SocialError(String(localized: "This route is too long to share."))
            }
            let record = CKRecord(recordType: "SharedRoute", recordID: Self.routeRecordID(route.id))
            record["owner"] = me.code
            record["name"] = route.name
            record["distance"] = route.distanceMeters
            record["sharedAt"] = Date()
            record["data"] = data
            try await self.save([record])
        }
    }

    func unshare(_ route: Route) async {
        mySharedRouteIDs.remove(route.id)
        if isDemo { return }
        await work { _ = try await self.database.deleteRecord(withID: Self.routeRecordID(route.id)) }
    }

    /// A friend's route as a new route of the runner's own, to save.
    func copy(of friendRoute: FriendRoute) -> Route {
        var route = friendRoute.route
        route.id = UUID()
        route.createdAt = Date()
        if let owner = profile(for: friendRoute.ownerCode) {
            route.name = String(localized: "\(friendRoute.route.name) (from \(owner.name))")
        }
        return route
    }

    nonisolated private static func routeRecordID(_ id: UUID) -> CKRecord.ID {
        CKRecord.ID(recordName: "route-\(id.uuidString.lowercased())")
    }

    // MARK: CloudKit

    private func checkAccount() async throws {
        switch try await container.accountStatus() {
        case .available: return
        case .noAccount, .restricted:
            throw SocialError(String(localized: "Sign in to iCloud in the Settings app to share runs with friends."))
        default:
            throw SocialError(String(localized: "iCloud is not ready right now. Try again in a moment."))
        }
    }

    /// A new code nobody has yet, with an empty profile saved under it.
    private func claimNewCode() async throws -> String {
        for _ in 0..<5 {
            let code = FriendCode.make()
            let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: "profile-\(code)"))
            record["code"] = code
            do {
                // Saving a new record "only if unchanged" fails when someone already has this code.
                let (results, _) = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .ifServerRecordUnchanged, atomically: false)
                if let result = results.values.first { _ = try result.get() }
                return code
            } catch let error as CKError where error.code == .serverRecordChanged {
                continue
            }
        }
        throw SocialError(String(localized: "Could not make a friend code. Try again."))
    }

    private func saveProfile(_ profile: FriendProfile) async throws {
        let record = CKRecord(recordType: "Profile", recordID: CKRecord.ID(recordName: "profile-\(profile.code)"))
        record["code"] = profile.code
        record["name"] = profile.name
        record["weeklyKilometers"] = profile.weeklyKilometers
        record["weekStart"] = profile.weekStart
        record["streakWeeks"] = profile.streakWeeks
        record["goal"] = profile.goal
        record["updatedAt"] = profile.updatedAt
        try await save([record])
        saveCache()
    }

    private func shareNewRuns(_ runs: [RunSummary], code: String, health: HealthService) async throws {
        let recent = SocialStats.runsToShare(runs, now: Date())
        var shared = sharedRunIDs
        let new = recent.filter { !shared.contains(SharedRun.id(for: $0.id)) }
        var records: [CKRecord] = []
        for run in new.prefix(40) {
            var track: [GeoPoint] = []
            if shareMaps {
                track = await health.route(for: run.id).map { GeoPoint(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
            }
            let item = SharedRun.from(run, ownerCode: code, track: track, trimEndsMeters: hideMapEnds ? 300 : 0)
            let record = CKRecord(recordType: "Run", recordID: CKRecord.ID(recordName: item.id))
            record["owner"] = code
            record["startDate"] = item.startDate
            record["duration"] = item.duration
            record["distance"] = item.distanceMeters
            record["heartRate"] = item.averageHeartRate
            record["track"] = Polyline.encode(item.track)
            records.append(record)
        }
        if !records.isEmpty {
            try await save(records)
            for record in records { shared.insert(record.recordID.recordName) }
            sharedRunIDs = shared
        }
    }

    private func loadFriends() async throws {
        guard let me else { return }
        let since = Date().addingTimeInterval(-Double(SocialStats.feedDays) * 86_400)
        let codes = followedCodes

        if !codes.isEmpty {
            let results = try await database.records(for: codes.map { CKRecord.ID(recordName: "profile-\($0)") })
            friends = codes.compactMap { code in
                (try? results[CKRecord.ID(recordName: "profile-\(code)")]?.get()).flatMap(Self.profile(from:))
            }
            feed = try await query("Run", NSPredicate(format: "owner IN %@ AND startDate >= %@", codes, since as NSDate),
                                   sort: [NSSortDescriptor(key: "startDate", ascending: false)], limit: 200)
                .compactMap(Self.run(from:))
            friendRoutes = try await query("SharedRoute", NSPredicate(format: "owner IN %@", codes),
                                           sort: [NSSortDescriptor(key: "sharedAt", ascending: false)], limit: 100)
                .compactMap(Self.friendRoute(from:))
        } else {
            friends = []
            feed = []
            friendRoutes = []
        }

        myRuns = try await query("Run", NSPredicate(format: "owner == %@ AND startDate >= %@", me.code, since as NSDate),
                                 sort: [NSSortDescriptor(key: "startDate", ascending: false)], limit: 60)
            .compactMap(Self.run(from:))
        let myRoutes = try await query("SharedRoute", NSPredicate(format: "owner == %@", me.code), limit: 200)
        mySharedRouteIDs = Set(myRoutes.compactMap { UUID(uuidString: $0.recordID.recordName.replacingOccurrences(of: "route-", with: "")) })
        followers = try await query("Follow", NSPredicate(format: "followee == %@", me.code), limit: 200)
            .compactMap { record in
                guard let code = record["follower"] as? String else { return nil }
                return Follower(code: code, name: record["followerName"] as? String ?? FriendCode.display(code))
            }

        let runIDs = (feed + myRuns).map(\.id)
        var given: [String: [Kudos]] = [:]
        for chunk in stride(from: 0, to: runIDs.count, by: 100) {
            let ids = Array(runIDs[chunk..<min(chunk + 100, runIDs.count)])
            for record in try await query("Kudos", NSPredicate(format: "run IN %@", ids), limit: 400) {
                guard let run = record["run"] as? String, let giver = record["giver"] as? String else { continue }
                given[run, default: []].append(Kudos(giver: giver, giverName: record["giverName"] as? String ?? ""))
            }
        }
        kudos = given
        saveCache()
    }

    private func query(_ type: String, _ predicate: NSPredicate, sort: [NSSortDescriptor] = [], limit: Int = 100) async throws -> [CKRecord] {
        let query = CKQuery(recordType: type, predicate: predicate)
        query.sortDescriptors = sort
        let (results, _) = try await database.records(matching: query, resultsLimit: limit)
        return results.compactMap { try? $0.1.get() }
    }

    /// Saves records, overwriting the fields given (the runner owns them all).
    private func save(_ records: [CKRecord]) async throws {
        for chunk in stride(from: 0, to: records.count, by: 200) {
            let (results, _) = try await database.modifyRecords(saving: Array(records[chunk..<min(chunk + 200, records.count)]), deleting: [], savePolicy: .changedKeys, atomically: false)
            for result in results.values { _ = try result.get() }
        }
    }

    private func work(_ body: @escaping () async throws -> Void) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await body()
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }

    private func saveCache() {
        let cache = Cache(me: me, friends: friends, feed: feed)
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
    }

    nonisolated private static func describe(_ error: Error) -> String {
        if let error = error as? SocialError { return error.message }
        if let error = error as? CKError {
            switch error.code {
            case .notAuthenticated:
                return String(localized: "Sign in to iCloud in the Settings app to share runs with friends.")
            case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                return String(localized: "Could not reach iCloud. Check your internet connection and try again.")
            default:
                if error.localizedDescription.localizedCaseInsensitiveContains("record type") {
                    return String(localized: "Following is not fully set up in iCloud yet (the schema is not deployed).")
                }
            }
        }
        return error.localizedDescription
    }

    // MARK: Records

    nonisolated private static func profile(from record: CKRecord) -> FriendProfile? {
        guard let code = record["code"] as? String else { return nil }
        return FriendProfile(
            code: code,
            name: record["name"] as? String ?? FriendCode.display(code),
            weeklyKilometers: record["weeklyKilometers"] as? [Double] ?? [],
            weekStart: record["weekStart"] as? Date ?? Date(),
            streakWeeks: (record["streakWeeks"] as? NSNumber)?.intValue ?? 0,
            goal: record["goal"] as? String,
            updatedAt: record["updatedAt"] as? Date ?? record.modificationDate ?? Date()
        )
    }

    nonisolated private static func run(from record: CKRecord) -> SharedRun? {
        guard let owner = record["owner"] as? String, let start = record["startDate"] as? Date else { return nil }
        return SharedRun(
            id: record.recordID.recordName,
            ownerCode: owner,
            startDate: start,
            duration: record["duration"] as? Double ?? 0,
            distanceMeters: record["distance"] as? Double ?? 0,
            averageHeartRate: record["heartRate"] as? Double,
            track: Polyline.decode(record["track"] as? String ?? "")
        )
    }

    nonisolated private static func friendRoute(from record: CKRecord) -> FriendRoute? {
        guard let owner = record["owner"] as? String, let data = record["data"] as? Data,
              let route = try? JSONDecoder().decode(Route.self, from: data) else { return nil }
        return FriendRoute(ownerCode: owner, route: route, sharedAt: record["sharedAt"] as? Date ?? record.creationDate ?? Date())
    }
}

struct SocialError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
