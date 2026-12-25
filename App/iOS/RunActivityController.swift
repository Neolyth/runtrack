import ActivityKit
import Foundation
import RunTrackCore

/// Shows the run on the lock screen and in the Dynamic Island while it is being recorded.
@MainActor
final class RunActivityController {
    private var activity: Activity<RunActivityAttributes>?
    private var shown: LiveRunSnapshot?
    private var shownAt = Date.distantPast
    /// Updates go out one after the other, so an older one never lands last.
    private var pending: Task<Void, Never>?
    /// Why the last start did not show anything.
    private(set) var problem: String?

    /// After this long without news the lock screen says so instead of counting on.
    private static let staleAfter: TimeInterval = 180

    init() {
        // Left over from a run during which the app was closed.
        endAll()
    }

    /// Call while the app is open. Does nothing when Live Activities are off in iOS Settings.
    func start(_ run: LiveRunSnapshot, now: Date = Date()) {
        endAll()
        problem = nil
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            problem = "Live Activities are off"
            return
        }
        do {
            activity = try Activity.request(attributes: RunActivityAttributes(), content: content(run, now: now))
            shown = run
            shownAt = now
        } catch {
            problem = String(describing: error)
            RunLog.shared.event("live-activity", ["error": error.localizedDescription])
        }
    }

    /// Call as often as you like: it only sends what is worth sending.
    func update(_ run: LiveRunSnapshot, now: Date = Date()) {
        guard let activity, let shown, run.shouldReplace(shown, after: now.timeIntervalSince(shownAt)) else { return }
        self.shown = run
        shownAt = now
        let content = content(run, now: now)
        enqueue { await activity.update(content) }
    }

    /// Leaves the totals on the lock screen for a while.
    func finish(_ run: LiveRunSnapshot) {
        guard let activity else { return }
        self.activity = nil
        let content = ActivityContent(state: run, staleDate: nil)
        enqueue { await activity.end(content, dismissalPolicy: .after(Date().addingTimeInterval(15 * 60))) }
    }

    /// Takes every run off the lock screen now.
    func endAll() {
        activity = nil
        shown = nil
        let old = Activity<RunActivityAttributes>.activities
        guard !old.isEmpty else { return }
        enqueue {
            for activity in old { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func content(_ run: LiveRunSnapshot, now: Date) -> ActivityContent<LiveRunSnapshot> {
        ActivityContent(state: run, staleDate: now.addingTimeInterval(Self.staleAfter))
    }

    private func enqueue(_ work: @escaping () async -> Void) {
        let before = pending
        pending = Task {
            await before?.value
            await work()
        }
    }
}
