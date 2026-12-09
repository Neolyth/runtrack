import Foundation
import RunTrackCore
import WatchConnectivity

/// Sends the next two weeks of the plan to the Watch, so it can show and guide the
/// day's session without the phone on the run.
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()
    private var pending: [String: Any]?

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil { session.delegate = self }
        if session.activationState != .activated { session.activate() }
    }

    func send(_ plan: WatchPlan?) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = plan.flatMap { try? encoder.encode($0) } ?? Data()
        pending = ["plan": data]
        flush()
    }

    private func flush() {
        guard WCSession.isSupported(), let pending else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        do {
            // The context is replaced as a whole, so keep keys other features put there.
            var context = session.applicationContext
            context.merge(pending) { _, new in new }
            try session.updateApplicationContext(context)
            self.pending = nil
        } catch {
            // Tried again on the next change or activation.
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.flush() }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        DispatchQueue.main.async { self.flush() }
    }
}
