import Foundation
import RunTrackCore

/// Sends the next two weeks of the plan to the Watch, so it can show and guide the
/// day's session without the phone on the run. Goes through RouteSync, the app's one
/// WatchConnectivity delegate.
enum WatchSync {
    static func send(_ plan: WatchPlan?) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = plan.flatMap { try? encoder.encode($0) } ?? Data()
        RouteSync.shared.activate()
        RouteSync.shared.updateContext(["plan": data])
    }
}
