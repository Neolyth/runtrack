import RunTrackCore
import SwiftUI

@main
struct RunTrackWatchApp: App {
    @StateObject private var workout = WorkoutManager()
    @StateObject private var plan = PlanReceiver()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(workout)
                .environmentObject(plan)
                .onAppear { workout.requestAuthorization() }
        }
    }
}

private enum WatchTheme {
    static let teal = Color(red: 0.16, green: 0.84, blue: 0.76)
    static let blue = Color(red: 0.25, green: 0.52, blue: 1.0)
    static let heart = Color(red: 1.0, green: 0.3, blue: 0.4)
    static let purple = Color(red: 0.62, green: 0.5, blue: 1.0)
    static let gradient = LinearGradient(colors: [teal, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
}

struct WatchRootView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        switch workout.phase {
        case .idle:
            StartView()
        case .running, .paused:
            TabView {
                LiveMetricsView()
                ControlsView()
            }
            .tabViewStyle(.page)
        case .saving:
            ProgressView("Saving your run")
        case .finished:
            SummaryView()
        }
    }
}

private struct StartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @EnvironmentObject private var plan: PlanReceiver

    var body: some View {
        if let session = plan.todaysSession {
            PlannedStartView(session: session)
        } else {
            FreeStartView(next: plan.nextSession)
        }
    }
}

private struct FreeStartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    let next: PlannedSession?

    var body: some View {
        VStack(spacing: 8) {
            Button {
                workout.start()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "figure.run")
                        .font(.system(size: 34, weight: .bold))
                    Text("Start")
                        .font(.headline)
                }
                .foregroundStyle(.white)
                .frame(width: 108, height: 108)
                .background(WatchTheme.gradient, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start run")

            if let error = workout.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else if let next {
                Text("Rest day · next: \(next.date.formatted(.dateTime.weekday(.abbreviated))), \(next.title)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            } else {
                Text("Outdoor run")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Today's plan session, ready to start with step-by-step guidance.
private struct PlannedStartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    let session: PlannedSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("TODAY")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchTheme.teal)
                Text(session.title)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(2)
                Text(session.summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                Button {
                    workout.start(session)
                } label: {
                    Label("Start", systemImage: "play.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(WatchTheme.gradient, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                if let error = workout.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                ForEach(session.steps.filter { $0.kind != .recover }.prefix(4)) { step in
                    HStack {
                        Text(step.label).font(.caption2)
                        Spacer()
                        Text(step.lengthText).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Button("Free run") { workout.start() }
                    .font(.footnote)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 4)
        }
    }
}

/// The step the runner is on, what is left of it, and the target pace.
private struct StepHeader: View {
    let guide: SessionGuide
    let elapsed: Double
    let meters: Double

    var body: some View {
        if let step = guide.current {
            let feedback = guide.feedback(elapsed: elapsed, meters: meters)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(step.label)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(step.kind == .run ? WatchTheme.purple : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(guide.remainingText(elapsed: elapsed, meters: meters))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                ProgressView(value: guide.progress(elapsed: elapsed, meters: meters))
                    .tint(step.kind == .run ? WatchTheme.purple : .gray)
                if let pace = step.pace {
                    HStack(spacing: 4) {
                        Image(systemName: icon(feedback))
                            .font(.system(size: 11, weight: .bold))
                        Text("\(pace.formatted) /km")
                            .font(.system(size: 13, weight: .medium, design: .rounded))
                            .monospacedDigit()
                    }
                    .foregroundStyle(color(feedback))
                }
            }
        } else {
            Label("Session done", systemImage: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(WatchTheme.teal)
        }
    }

    private func icon(_ feedback: SessionGuide.PaceFeedback) -> String {
        switch feedback {
        case .onPace: return "checkmark"
        case .tooFast: return "arrow.down"
        case .tooSlow: return "arrow.up"
        case .none: return "target"
        }
    }

    private func color(_ feedback: SessionGuide.PaceFeedback) -> Color {
        switch feedback {
        case .onPace: return WatchTheme.teal
        case .tooFast, .tooSlow: return .orange
        case .none: return .secondary
        }
    }
}

private struct LiveMetricsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let guided = workout.guide != nil
            VStack(alignment: .leading, spacing: 0) {
                if let guide = workout.guide {
                    StepHeader(guide: guide, elapsed: workout.elapsed, meters: workout.distanceMeters)
                        .padding(.bottom, 2)
                }
                Text(RunFormat.duration(workout.elapsed))
                    .font(.system(size: guided ? 26 : 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(workout.phase == .paused ? Color.orange : Color.yellow)
                row(value: RunFormat.kilometers(workout.distanceMeters), unit: "KM", color: .white, size: guided ? 22 : 28)
                if let guide = workout.guide, guide.current?.pace != nil {
                    row(value: RunFormat.pace(guide.stepPace(elapsed: workout.elapsed, meters: workout.distanceMeters)), unit: "/KM STEP", color: WatchTheme.teal, size: 22)
                } else {
                    row(value: RunFormat.pace(workout.pace), unit: "/KM", color: WatchTheme.teal, size: guided ? 22 : 28)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(workout.heartRate > 0 ? String(Int(workout.heartRate.rounded())) : "––")
                        .font(.system(size: guided ? 22 : 28, weight: .medium, design: .rounded))
                        .monospacedDigit()
                    Image(systemName: "heart.fill")
                        .font(.footnote)
                        .foregroundStyle(WatchTheme.heart)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 8)
        }
    }

    private func row(value: String, unit: String, color: Color, size: CGFloat = 28) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: size, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
            Text(unit)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(color.opacity(0.8))
        }
    }
}

private struct ControlsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                control(title: "End", icon: "xmark", color: .red) { workout.end() }
                if workout.phase == .paused {
                    control(title: "Resume", icon: "play.fill", color: .green) { workout.resume() }
                } else {
                    control(title: "Pause", icon: "pause.fill", color: .orange) { workout.pause() }
                }
            }
            if let guide = workout.guide, !guide.isFinished {
                control(title: "Next step", icon: "forward.end.fill", color: WatchTheme.purple) { workout.skipStep() }
            }
        }
    }

    private func control(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        VStack(spacing: 4) {
            Button(action: action) {
                Image(systemName: icon)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(color)
                    .frame(width: 64, height: 52)
                    .background(color.opacity(0.22), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            Text(title)
                .font(.footnote)
        }
    }
}

private struct SummaryView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Label("Run saved", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(WatchTheme.teal)
                if let session = workout.plannedSession {
                    Text(workout.guide?.isFinished == true ? "\(session.title): all steps done" : session.title)
                        .font(.footnote)
                        .foregroundStyle(WatchTheme.purple)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(RunFormat.kilometers(workout.distanceMeters))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("KM")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Text("\(RunFormat.duration(workout.elapsed))  ·  \(RunFormat.pace(workout.pace)) /km")
                    .font(.system(.body, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let error = workout.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button("Done") { workout.dismissSummary() }
                    .tint(WatchTheme.blue)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
        }
    }
}
