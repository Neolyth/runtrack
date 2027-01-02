import Foundation
import RunTrackCore

/// The footpaths and streets around each saved route, downloaded from OpenStreetMap ahead of
/// the run and kept in a file per route. With them the guide can lead the runner to the route
/// from wherever they start, and find a new way back when they leave it, with no connection.
///
/// The iPhone downloads them when a route is saved and sends them to the Watch. The Watch can
/// also download them itself when it is online and has none.
final class PathNetworkStore: @unchecked Sendable {
    static let shared = PathNetworkStore()

    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("paths", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()
    private let lock = NSLock()
    private var downloading: Set<UUID> = []
    private var lastFailure: [UUID: Date] = [:]

    private func url(for id: UUID) -> URL { folder.appendingPathComponent("\(id.uuidString).json") }

    /// The saved paths for a route, if they fit it as it is now.
    func network(for route: Route) -> PathNetwork? {
        guard let data = try? Data(contentsOf: url(for: route.id)),
              let network = try? JSONDecoder().decode(PathNetwork.self, from: data),
              network.fits(route) else { return nil }
        return network
    }

    func hasNetwork(for route: Route) -> Bool { network(for: route) != nil }

    /// Saves paths received from the iPhone.
    func save(_ data: Data, for id: UUID) {
        try? data.write(to: url(for: id), options: .atomic)
    }

    /// The file for a route, for sending it to the Watch.
    func fileURL(for route: Route) -> URL? {
        hasNetwork(for: route) ? url(for: route.id) : nil
    }

    /// Removes the paths of routes no longer kept.
    func keepOnly(_ routes: [Route]) {
        let keep = Set(routes.map { "\($0.id.uuidString).json" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where !keep.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
    }

    /// The paths for a route: the saved ones, or downloaded now. Nil when offline or the
    /// download failed (tried again at most every 10 minutes).
    @discardableResult
    func fetch(for route: Route) async -> PathNetwork? {
        // Paths saved before footpaths and steps were told apart are fetched once more, and used until then.
        let saved = network(for: route)
        if let saved, saved.namesWays { return saved }
        let id = route.id
        let allowed: Bool = lock.withLock {
            if downloading.contains(id) { return false }
            if let failed = lastFailure[id], Date().timeIntervalSince(failed) < 600 { return false }
            downloading.insert(id)
            return true
        }
        guard allowed else { return saved }
        defer { _ = lock.withLock { downloading.remove(id) } }
        do {
            let (data, response) = try await URLSession.shared.data(for: OverpassPaths.urlRequest(around: route))
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
                throw OverpassPaths.Failure.badResponse("HTTP \(status)")
            }
            let network = try OverpassPaths.parse(data, for: route)
            guard !network.isEmpty else { throw OverpassPaths.Failure.badResponse("no paths") }
            save(try JSONEncoder().encode(network), for: id)
            setLastResult("downloaded \(network.nodeCount) nodes", for: id)
            return network
        } catch {
            lock.withLock { lastFailure[id] = Date() }
            setLastResult("failed: \(error)", for: id)
            return saved
        }
    }

    /// What happened at the last download for a route, for the run log.
    func lastResult(for id: UUID) -> String? {
        (UserDefaults.standard.dictionary(forKey: "pathsResults") as? [String: String])?[id.uuidString]
    }

    private func setLastResult(_ text: String, for id: UUID) {
        let stamp = ISO8601DateFormatter().string(from: Date())
        var all = (UserDefaults.standard.dictionary(forKey: "pathsResults") as? [String: String]) ?? [:]
        all[id.uuidString] = "\(text) at \(stamp)"
        UserDefaults.standard.set(all, forKey: "pathsResults")
    }

    /// Downloads, one after the other, the paths of routes that have none yet.
    func fetchMissing(for routes: [Route], then done: (@Sendable (Route) -> Void)? = nil) {
        let missing = routes.filter { !hasNetwork(for: $0) }
        guard !missing.isEmpty else { return }
        Task.detached(priority: .utility) {
            for route in missing {
                if await self.fetch(for: route) != nil { done?(route) }
            }
        }
    }
}
