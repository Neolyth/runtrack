import ActivityKit
import AppIntents
import RunTrackCore

/// The Live Activity of a run, shared by the app (which starts and updates it) and the
/// RunTrackLive extension (which draws it on the lock screen and in the Dynamic Island).
struct RunActivityAttributes: ActivityAttributes {
    typealias ContentState = LiveRunSnapshot
}

/// The Pause and Resume button. The system runs it inside the app, not in the extension.
struct PauseRunIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume the run"
    static let isDiscoverable = false

    @Parameter(title: "Pause") var pause: Bool

    init() {}

    init(pause: Bool) {
        self.pause = pause
    }

    func perform() async throws -> some IntentResult {
        await RunRemote.setPaused(pause)
        return .result()
    }
}

/// Connects the button to the run being recorded.
@MainActor
enum RunRemote {
    /// Set by the app while a run is being recorded.
    static var handler: ((Bool) -> Void)?

    static func setPaused(_ paused: Bool) async {
        if let handler {
            handler(paused)
        } else {
            // The app was closed during the run, so there is nothing left to pause.
            for activity in Activity<RunActivityAttributes>.activities {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }
}
