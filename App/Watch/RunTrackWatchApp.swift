import RunTrackCore
import SwiftUI

@main
struct RunTrackWatchApp: App {
    @StateObject private var workout = WorkoutManager()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(workout)
                .onAppear { workout.requestAuthorization() }
        }
    }
}

private enum WatchTheme {
    static let teal = Color(red: 0.16, green: 0.84, blue: 0.76)
    static let blue = Color(red: 0.25, green: 0.52, blue: 1.0)
    static let heart = Color(red: 1.0, green: 0.3, blue: 0.4)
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
            } else {
                Text("Outdoor run")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct LiveMetricsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 0) {
                Text(RunFormat.duration(workout.elapsed))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(workout.phase == .paused ? Color.orange : Color.yellow)
                row(value: RunFormat.kilometers(workout.distanceMeters), unit: "KM", color: .white)
                row(value: RunFormat.pace(workout.pace), unit: "/KM", color: WatchTheme.teal)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(workout.heartRate > 0 ? String(Int(workout.heartRate.rounded())) : "––")
                        .font(.system(size: 28, weight: .medium, design: .rounded))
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

    private func row(value: String, unit: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value)
                .font(.system(size: 28, weight: .medium, design: .rounded))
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
        HStack(spacing: 14) {
            control(title: "End", icon: "xmark", color: .red) { workout.end() }
            if workout.phase == .paused {
                control(title: "Resume", icon: "play.fill", color: .green) { workout.resume() }
            } else {
                control(title: "Pause", icon: "pause.fill", color: .orange) { workout.pause() }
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
