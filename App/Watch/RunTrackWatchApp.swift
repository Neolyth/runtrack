import MapKit
import RunTrackCore
import SwiftUI

@main
struct RunTrackWatchApp: App {
    @StateObject private var workout = WorkoutManager()
    @StateObject private var routes = RouteStore(demo: WorkoutManager.isDemo)

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(workout)
                .environmentObject(routes)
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
    @State private var path: [String] = WorkoutManager.isDemo && UserDefaults.standard.string(forKey: "screen") == "routes" ? ["routes"] : []

    var body: some View {
        switch workout.phase {
        case .idle:
            NavigationStack(path: $path) {
                StartView()
                    .navigationDestination(for: String.self) { _ in WatchRoutesView() }
            }
        case .running, .paused:
            TabView {
                if workout.route != nil {
                    WatchNavigationView()
                }
                LiveMetricsView()
                if workout.route != nil {
                    WatchRouteMapView()
                }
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
            }
            NavigationLink(value: "routes") {
                HStack(spacing: 6) {
                    Image(systemName: workout.route == nil ? "map" : "point.topleft.down.to.point.bottomright.curvepath.fill")
                        .foregroundStyle(WatchTheme.teal)
                    Text(workout.route.map { "\($0.name)" } ?? "Follow a route")
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Pick a route from the iPhone, or plan a loop right here.
struct WatchRoutesView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @EnvironmentObject private var store: RouteStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("watchLoopKilometers") private var kilometers = 5.0
    @AppStorage("watchLoopTerrain") private var terrainRaw = Terrain.any.rawValue
    @State private var isPlanning = false
    @State private var planned: Route?
    @State private var errorText: String?

    var body: some View {
        List {
            if workout.route != nil {
                Button(role: .destructive) {
                    workout.route = nil
                    dismiss()
                } label: {
                    Label("No route", systemImage: "xmark.circle")
                }
            }

            Section("Loop from here") {
                Stepper(value: $kilometers, in: 1...30, step: 1) {
                    Text("\(Int(kilometers)) km")
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                }
                Picker("Terrain", selection: $terrainRaw) {
                    ForEach(Terrain.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Button {
                    Task { await planLoop() }
                } label: {
                    if isPlanning {
                        HStack { ProgressView().frame(width: 20); Text("Finding a loop") }
                    } else {
                        Label("Find a loop", systemImage: "sparkle.magnifyingglass")
                    }
                }
                .disabled(isPlanning)
                if let planned {
                    routeButton(planned)
                }
                if let errorText {
                    Text(errorText)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }

            Section("From your iPhone") {
                if store.routes.isEmpty {
                    Text("Save a route in RunTrack on your iPhone and it appears here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(store.routes) { route in
                    routeButton(route)
                }
            }

            Section {
                Toggle("Spoken directions", isOn: $workout.voiceOn)
            } footer: {
                Text("Through your AirPods or the Watch speaker. Your wrist taps at every turn either way.")
            }
        }
        .navigationTitle("Routes")
    }

    private func routeButton(_ route: Route) -> some View {
        Button {
            workout.route = route
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.name)
                        .font(.headline)
                        .lineLimit(2)
                    Text("\(RunFormat.kilometers(route.distanceMeters)) km · \(Int(route.ascentMeters)) m up")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if workout.route?.id == route.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(WatchTheme.teal)
                }
            }
        }
    }

    private func planLoop() async {
        isPlanning = true
        errorText = nil
        defer { isPlanning = false }
        do {
            planned = try await RoutePlanner.loopFromHere(kilometers: kilometers, terrain: Terrain(rawValue: terrainRaw) ?? .any)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

/// The next turn, big enough to read while running.
private struct WatchNavigationView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        if let status = workout.guidance {
            VStack(spacing: 4) {
                Image(systemName: status.symbolName)
                    .font(.system(size: 50, weight: .bold))
                    .foregroundStyle(status.isOffRoute ? Color.orange : WatchTheme.teal)
                    .frame(height: 60)
                if let meters = status.metersToNextTurn, !status.isOffRoute, !status.isApproaching, !status.isFinished {
                    Text(meters >= 1000 ? String(format: "%.1f km", meters / 1000) : "\(GuidanceCue.rounded(meters)) m")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                Text(status.headline)
                    .font(.headline)
                if let street = detail(status) {
                    Text(street)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("\(RunFormat.kilometers(status.remainingMeters)) km to go")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(WatchTheme.blue)
                    .monospacedDigit()
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView()
        }
    }

    private func detail(_ status: GuidanceStatus) -> String? {
        if status.isOffRoute { return "\(Int(status.metersFromRoute)) m from the route" }
        if status.isApproaching { return "\(Int(status.metersFromRoute)) m away" }
        return status.nextTurn?.street.map { "onto \($0)" }
    }
}

/// The planned route and the path run so far.
private struct WatchRouteMapView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @State private var camera: MapCameraPosition = WorkoutManager.isDemo ? .automatic : .userLocation(followsHeading: true, fallback: .automatic)

    var body: some View {
        Map(position: $camera) {
            if let route = workout.route {
                MapPolyline(coordinates: route.coordinates)
                    .stroke(WatchTheme.teal.opacity(0.7), lineWidth: 6)
            }
            if workout.trail.count > 1 {
                MapPolyline(coordinates: workout.trail)
                    .stroke(WatchTheme.blue, lineWidth: 4)
            }
            if WorkoutManager.isDemo, let last = workout.trail.last {
                Annotation("", coordinate: last) {
                    Circle().fill(WatchTheme.blue).frame(width: 12, height: 12).overlay(Circle().stroke(.white, lineWidth: 2))
                }
            } else {
                UserAnnotation()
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
