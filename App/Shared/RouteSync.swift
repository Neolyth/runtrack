import Foundation
import RunTrackCore
import WatchConnectivity

/// The one WatchConnectivity delegate of the app. Copies saved routes from the iPhone to the
/// Watch, so they can be followed on a run without the phone. Other features share it:
/// put values in the application context with `updateContext`, and read them on the Watch
/// with `onContext`. Only one object may be the session's delegate, so do not make another.
final class RouteSync: NSObject, WCSessionDelegate {
    static let shared = RouteSync()

    /// Called on the Watch when a new list of routes arrives.
    var onReceiveRoutes: (([Route]) -> Void)?
    /// Called on the Watch with the whole application context whenever it changes.
    var onContext: [([String: Any]) -> Void] = []
    private var waiting: [Route]?
    /// Context keys set before the session was active, sent once it is.
    private var pendingContext: [String: Any] = [:]
    private var activated = false

    func activate() {
        guard WCSession.isSupported(), !activated else { return }
        activated = true
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    #if os(iOS)
    /// Sends the whole list. Only the newest list matters, so older transfers still queued are dropped.
    func send(_ routes: [Route]) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { waiting = routes; return }
        guard session.isPaired, session.isWatchAppInstalled else { return }
        // Fewer points keeps the transfer small; a few meters is invisible on a run.
        let light = routes.map { $0.simplified(tolerance: 3) }
        guard let data = try? JSONEncoder().encode(light) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("routes-\(UUID().uuidString).json")
        guard (try? data.write(to: url)) != nil else { return }
        for transfer in session.outstandingFileTransfers where transfer.file.metadata?["kind"] as? String == "routes" {
            transfer.cancel()
        }
        session.transferFile(url, metadata: ["kind": "routes"])
        updateContext(["openRouteServiceKey": UserDefaults.standard.string(forKey: "openRouteServiceKey") ?? ""])
    }

    /// Sends the paths around a route (for finding ways offline), once per download.
    func sendPaths(for route: Route) {
        guard WCSession.isSupported(), let file = PathNetworkStore.shared.fileURL(for: route) else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        let stamp = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
        let key = "\(route.id.uuidString)-\(Int(stamp))"
        var sent = Set(UserDefaults.standard.stringArray(forKey: "sentPaths") ?? [])
        guard !sent.contains(key) else { return }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("paths-\(UUID().uuidString).json")
        guard (try? FileManager.default.copyItem(at: file, to: copy)) != nil else { return }
        session.transferFile(copy, metadata: ["kind": "paths", "routeID": route.id.uuidString])
        sent.insert(key)
        UserDefaults.standard.set(Array(sent), forKey: "sentPaths")
    }

    /// Sets some keys of the application context and keeps the others.
    func updateContext(_ values: [String: Any]) {
        guard WCSession.isSupported() else { return }
        for (key, value) in values { pendingContext[key] = value }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var context = session.applicationContext
        for (key, value) in pendingContext { context[key] = value }
        do {
            try session.updateApplicationContext(context)
            pendingContext = [:]
        } catch {
            // Kept in pendingContext and tried again with the next update or activation.
        }
    }

    /// A run log from the Watch, kept to be shared from Settings.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["kind"] as? String == "runlog", let name = file.metadata?["name"] as? String else { return }
        RunLog.receive(file.fileURL, name: name)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        #if os(iOS)
        if activationState == .activated {
            DispatchQueue.main.async {
                if let waiting = self.waiting {
                    self.waiting = nil
                    self.send(waiting)
                }
                if !self.pendingContext.isEmpty { self.updateContext([:]) }
            }
        }
        #else
        // Whatever the iPhone sent while the Watch app was not running.
        let context = session.receivedApplicationContext
        if !context.isEmpty {
            for handler in onContext { handler(context) }
        }
        #endif
    }

    #if os(watchOS)
    /// Sends a finished run's log to the iPhone.
    func sendRunLog(_ url: URL) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        WCSession.default.transferFile(url, metadata: ["kind": "runlog", "name": url.lastPathComponent])
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // The file is deleted when this returns, so read it now.
        if file.metadata?["kind"] as? String == "paths" {
            guard let id = (file.metadata?["routeID"] as? String).flatMap(UUID.init(uuidString:)),
                  let data = try? Data(contentsOf: file.fileURL) else { return }
            PathNetworkStore.shared.save(data, for: id)
            return
        }
        guard file.metadata?["kind"] as? String == "routes",
              let data = try? Data(contentsOf: file.fileURL),
              let routes = try? JSONDecoder().decode([Route].self, from: data) else { return }
        onReceiveRoutes?(routes)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        if let key = applicationContext["openRouteServiceKey"] as? String {
            UserDefaults.standard.set(key, forKey: "openRouteServiceKey")
        }
        for handler in onContext { handler(applicationContext) }
    }
    #endif
}
