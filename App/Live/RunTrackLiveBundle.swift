import ActivityKit
import RunTrackCore
import SwiftUI
import WidgetKit

/// The extension that draws a run in progress on the lock screen and in the Dynamic Island,
/// and the widget for the home screen.
@main
struct RunTrackLiveBundle: WidgetBundle {
    var body: some Widget {
        RunLiveActivity()
        WeekWidget()
    }
}

struct RunLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunActivityAttributes.self) { context in
            LiveRunView(run: context.state, isStale: context.isStale)
                .activityBackgroundTint(LiveRunView.background)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let run = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveValue(label: "kilometers", size: 30) { Text(RunFormat.kilometers(run.distanceMeters)) }
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    LiveValue(label: "time", size: 30) { LiveClock(run: run, isStale: context.isStale) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            LivePaceRow(run: run)
                            Spacer(minLength: 8)
                            if run.phase != .finished, !context.isStale {
                                LivePauseButton(isPaused: run.phase == .paused, size: 40)
                            }
                        }
                        LiveGuidanceRow(run: run)
                    }
                    .padding(.horizontal, 6)
                }
            } compactLeading: {
                // Close to a turn, the arrow; otherwise the runner.
                if let direction = run.shownDirection, direction.isUrgent {
                    LiveArrow(direction: direction)
                        .foregroundStyle(direction.isAwayFromRoute ? Theme.flame : Theme.teal)
                } else {
                    LiveIcon(run: run)
                }
            } compactTrailing: {
                Text(RunFormat.kilometers(run.distanceMeters))
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
            } minimal: {
                LiveIcon(run: run)
            }
            .keylineTint(Theme.teal)
        }
    }
}

struct LiveIcon: View {
    let run: LiveRunSnapshot

    var body: some View {
        switch run.phase {
        case .running: Image(systemName: "figure.run").foregroundStyle(Theme.teal)
        case .paused: Image(systemName: "pause.fill").foregroundStyle(Theme.flame)
        case .finished: Image(systemName: "checkmark").foregroundStyle(Theme.teal)
        }
    }
}
