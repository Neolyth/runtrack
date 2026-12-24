import AppIntents
import RunTrackCore
import SwiftUI

/// The run on the lock screen.
struct LiveRunView: View {
    /// Dark in light mode too: easier to read outdoors, and it saves power on an always-on screen.
    static let background = Color(red: 0.05, green: 0.09, blue: 0.16)

    let run: LiveRunSnapshot
    /// The app has not sent anything for a while, so the clock may be wrong.
    var isStale = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            status
            HStack(alignment: .center, spacing: 12) {
                LiveValue(label: "kilometers") { Text(RunFormat.kilometers(run.distanceMeters)) }
                LiveValue(label: "time") { LiveClock(run: run, isStale: isStale) }
                if run.phase != .finished, !isStale {
                    LivePauseButton(isPaused: run.phase == .paused, size: 48)
                }
            }
            LivePaceRow(run: run)
            LiveGuidanceRow(run: run)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var status: some View {
        if isStale {
            Label("Open RunTrack to continue", systemImage: "exclamationmark.triangle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.flame)
        } else if run.phase == .paused {
            Text("PAUSED")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.flame)
        } else if run.phase == .finished {
            Label("Run finished", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.teal)
        }
    }
}

/// A big number with its caption.
struct LiveValue<Value: View>: View {
    let label: LocalizedStringKey
    var size: CGFloat = 38
    @ViewBuilder let value: Value

    var body: some View {
        VStack(alignment: .leading, spacing: -2) {
            value
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Moving time. It ticks by itself, without updates from the app, and stands still while paused.
struct LiveClock: View {
    let run: LiveRunSnapshot
    var isStale = false

    var body: some View {
        if run.phase == .running, !isStale {
            Text(run.clockStart, style: .timer)
        } else {
            Text(RunFormat.duration(run.elapsedSeconds))
        }
    }
}

struct LivePauseButton: View {
    let isPaused: Bool
    let size: CGFloat

    var body: some View {
        Button(intent: PauseRunIntent(pause: !isPaused)) {
            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                .font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(isPaused ? Theme.teal : .white.opacity(0.18), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isPaused ? Text("Resume") : Text("Pause"))
    }
}

/// "5:21 avg pace /km   5:14 last km" on one line.
struct LivePaceRow: View {
    let run: LiveRunSnapshot

    var body: some View {
        HStack(spacing: 16) {
            pair(run.averagePace, "avg pace /km")
            pair(run.lastSplit, "last km")
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
    }

    private func pair(_ seconds: Double?, _ label: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(RunFormat.pace(seconds.map { Pace(secondsPerKilometer: $0) }))
                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                .monospacedDigit()
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.65))
        }
    }
}

/// The next turn when it is near, otherwise the step of the plan session, otherwise nothing.
struct LiveGuidanceRow: View {
    let run: LiveRunSnapshot

    var body: some View {
        if let direction = run.shownDirection {
            HStack(spacing: 8) {
                LiveArrow(direction: direction)
                    .font(.headline)
                Text(verbatim: direction.headline)
                    .font(.subheadline.weight(.semibold))
                Spacer(minLength: 4)
                if let text = direction.distanceText {
                    Text(verbatim: text)
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                }
            }
            .lineLimit(1)
            .foregroundStyle(direction.isAwayFromRoute ? Theme.flame : .white)
        } else if let step = run.step {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    if let rep = step.rep, let repeats = step.repeats {
                        Text(verbatim: "\(rep)/\(repeats)")
                            .monospacedDigit()
                            .foregroundStyle(Theme.teal)
                    }
                    Text(verbatim: step.label)
                    Spacer(minLength: 4)
                    if let endsAt = step.endsAt, endsAt > .now {
                        Text(timerInterval: Date.now...endsAt, countsDown: true)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 80, alignment: .trailing)
                    } else {
                        Text(verbatim: step.remaining).monospacedDigit()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                RepeatBar(rep: step.rep ?? 1, repeats: step.repeats ?? 1, share: step.share, tint: Theme.teal, height: 5)
            }
        }
    }
}

struct LiveArrow: View {
    let direction: LiveRunSnapshot.Direction

    var body: some View {
        Image(systemName: direction.symbolName)
            .rotationEffect(.degrees(direction.rotation))
    }
}

extension LiveRunSnapshot.Direction {
    /// "150 m" or "1.2 km".
    var distanceText: String? {
        meters.map { $0 >= 1000 ? String(format: "%.1f km", locale: Locale.current, $0 / 1000) : "\(GuidanceCue.rounded($0)) m" }
    }
}
