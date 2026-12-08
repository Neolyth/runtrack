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

struct WatchRootView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        switch workout.phase {
        case .idle:
            VStack(spacing: 10) {
                Button {
                    workout.start()
                } label: {
                    Label("Start run", systemImage: "figure.run")
                        .font(.headline)
                }
                .buttonStyle(.borderedProminent)
                if let error = workout.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        case .running, .paused:
            TabView {
                LiveMetricsView()
                ControlsView()
            }
            .tabViewStyle(.page)
        case .saving:
            ProgressView("Saving")
        case .finished:
            ScrollView {
                VStack(spacing: 6) {
                    Label("Run saved", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(RunFormat.kilometers(workout.distanceMeters)) km")
                        .font(.title2.bold())
                    Text(RunFormat.duration(workout.elapsed))
                        .monospacedDigit()
                    Text("\(RunFormat.pace(workout.pace)) /km")
                        .foregroundStyle(.secondary)
                    if let error = workout.errorMessage {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Button("Done") { workout.dismissSummary() }
                }
            }
        }
    }
}

private struct LiveMetricsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(alignment: .leading, spacing: 2) {
                Text(RunFormat.duration(workout.elapsed))
                    .font(.system(.title, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(workout.phase == .paused ? .orange : .yellow)
                Text("\(RunFormat.kilometers(workout.distanceMeters)) km")
                    .font(.system(.title2, design: .rounded))
                    .monospacedDigit()
                Text("\(RunFormat.pace(workout.pace)) /km")
                    .font(.system(.title3, design: .rounded))
                    .monospacedDigit()
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(.red)
                    Text(workout.heartRate > 0 ? String(Int(workout.heartRate.rounded())) : "–")
                        .font(.system(.title3, design: .rounded))
                        .monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
        }
    }
}

private struct ControlsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        HStack {
            Button {
                workout.end()
            } label: {
                Label("End", systemImage: "stop.fill")
            }
            .tint(.red)

            if workout.phase == .paused {
                Button {
                    workout.resume()
                } label: {
                    Label("Resume", systemImage: "play.fill")
                }
                .tint(.green)
            } else {
                Button {
                    workout.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                }
                .tint(.orange)
            }
        }
        .labelStyle(.iconOnly)
        .font(.title2)
    }
}
