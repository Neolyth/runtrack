import MapKit
import RunTrackCore
import SwiftUI

@main
struct RunTrackWatchApp: App {
    @StateObject private var workout = WorkoutManager()
    @StateObject private var routes = RouteStore(demo: WorkoutManager.isDemo)
    @StateObject private var plan = PlanReceiver()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(workout)
                .environmentObject(routes)
                .environmentObject(plan)
                .onAppear {
                    workout.onRunSaved = { [weak plan = plan] in plan?.add($0) }
                    workout.requestAuthorization()
                    plan.refreshRuns()
                    workout.warmUpVoice()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        plan.refreshRuns()
                        workout.warmUpVoice()
                    }
                }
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

enum RunPage: Hashable { case map, navigation, metrics, controls }

struct WatchRootView: View {
    @EnvironmentObject private var workout: WorkoutManager
    /// The map with stats on top, as the first page of a run. On by default; off in Routes.
    @AppStorage("watchMapPage") private var mapPage = true
    @State private var page: RunPage = WatchRootView.initialPage

    private static var initialPage: RunPage {
        switch UserDefaults.standard.string(forKey: "screen") {
        case "nav"?: return .navigation
        case "live"?, "guided"?, "recover"?, "fuel"?: return .metrics
        default: return UserDefaults.standard.object(forKey: "watchMapPage") as? Bool ?? true ? .map : .metrics
        }
    }
    @State private var path: [String] = WorkoutManager.isDemo && UserDefaults.standard.string(forKey: "screen") == "routes" ? ["routes"] : []

    var body: some View {
        switch workout.phase {
        case .idle:
            NavigationStack(path: $path) {
                StartView()
                    .navigationDestination(for: String.self) { _ in WatchRoutesView() }
            }
        case .running, .paused:
            TabView(selection: $page) {
                if mapPage {
                    WatchMapRunView()
                        .tag(RunPage.map)
                }
                if workout.route != nil {
                    WatchNavigationView()
                        .tag(RunPage.navigation)
                }
                LiveMetricsView()
                    .tag(RunPage.metrics)
                ControlsView()
                    .tag(RunPage.controls)
            }
            .tabViewStyle(.page)
            .overlay(alignment: .bottom) {
                if workout.fuelAlert != nil {
                    FuelCard { workout.dismissFuelAlert() }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: workout.fuelAlert != nil)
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
        let today = plan.today
        Group {
            if let today, today.isDone {
                DoneStartView(today: today, next: plan.nextSession)
            } else if let today {
                PlannedStartView(session: today.session)
            } else {
                FreeStartView(next: plan.nextSession)
            }
        }
        .onChange(of: today?.isDone) { _, isDone in
            // The finished session's route should not carry over to a free run.
            if isDone == true, let id = today?.session.routeID, workout.route?.id == id { workout.route = nil }
        }
    }
}

/// Today's session was run: what was done, what comes next, and a free run for those who want more.
private struct DoneStartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @EnvironmentObject private var plan: PlanReceiver
    let today: TodaysSession
    let next: PlannedSession?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Label("TODAY · DONE", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(WatchTheme.teal)
                Text(today.session.title)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(2)
                if let run = today.run {
                    Text(verbatim: "\(RunFormat.kilometers(run.distanceMeters)) km  ·  \(RunFormat.duration(run.duration))")
                        .font(.system(.body, design: .rounded))
                        .monospacedDigit()
                }
                if let next {
                    Text("Next: \("\(next.date.formatted(.dateTime.weekday(.abbreviated))), \(next.title)")")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Button { start(nil) } label: {
                    Label("Free run", systemImage: "play.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(Color.white.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                if let error = workout.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                RouteLink()
                    .padding(.top, 4)
                // For a session that was stopped by mistake.
                Button("Run it again") { start(today.session) }
                    .font(.footnote)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    private func start(_ session: PlannedSession?) {
        workout.start(session, maxHeartRate: plan.plan?.maxHeartRate, voiceOptions: plan.plan?.voiceOptions)
    }
}

private struct FreeStartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @EnvironmentObject private var plan: PlanReceiver
    let next: PlannedSession?

    var body: some View {
        VStack(spacing: 8) {
            Button {
                workout.start(maxHeartRate: plan.plan?.maxHeartRate, voiceOptions: plan.plan?.voiceOptions)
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
            }
            RouteLink()
        }
    }
}

/// Choose a route to follow, from the start screen.
private struct RouteLink: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        NavigationLink(value: "routes") {
            HStack(spacing: 6) {
                Image(systemName: workout.route == nil ? "map" : "point.topleft.down.to.point.bottomright.curvepath.fill")
                    .foregroundStyle(WatchTheme.teal)
                (workout.route.map { Text($0.name) } ?? Text("Follow a route"))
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

/// Today's plan session, ready to start with step-by-step guidance.
private struct PlannedStartView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @EnvironmentObject private var plan: PlanReceiver
    @EnvironmentObject private var routes: RouteStore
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
                    workout.start(session, maxHeartRate: plan.plan?.maxHeartRate, voiceOptions: plan.plan?.voiceOptions)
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
                if let fuel = FuelPlan(session: session).shortText {
                    Label(fuel, systemImage: "drop.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
                OutlineList(steps: session.steps)
                RouteLink()
                    .padding(.top, 4)
                Button("Free run") { workout.start(maxHeartRate: plan.plan?.maxHeartRate, voiceOptions: plan.plan?.voiceOptions) }
                    .font(.footnote)
            }
            .padding(.horizontal, 4)
        }
        .onAppear {
            // The route picked for this session on the iPhone, unless one was chosen here.
            if workout.route == nil, let id = session.routeID, let route = routes.routes.first(where: { $0.id == id }) {
                workout.route = route
            }
        }
    }
}

/// The session's steps, with repeated ones shown once under "3 ×".
private struct OutlineList: View {
    let steps: [WorkoutStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(SessionOutline(steps: steps).blocks.enumerated()), id: \.offset) { _, block in
                if block.repeats > 1 {
                    HStack(spacing: 8) {
                        Text(verbatim: "\(block.repeats) ×")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(WatchTheme.purple)
                        rows(block)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(WatchTheme.purple.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    rows(block).padding(.horizontal, 8)
                }
            }
        }
        .padding(.top, 2)
    }

    private func rows(_ block: StepBlock) -> some View {
        VStack(spacing: 3) {
            ForEach(Array(block.steps.enumerated()), id: \.offset) { _, step in
                HStack {
                    Text(step.label)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(step.lengthText)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .font(.caption2)
            }
        }
    }
}

/// The step the runner is on, what is left of it, and the target pace. Repeats show as "2/6"
/// with one bar each; during a break it shows how the last one went and what comes next.
private struct StepHeader: View {
    let guide: SessionGuide
    let elapsed: Double
    let meters: Double

    var body: some View {
        if let step = guide.current {
            let feedback = guide.feedback(elapsed: elapsed, meters: meters)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let here = guide.repeatPosition {
                        Text(verbatim: "\(here.rep)/\(here.repeats)")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(WatchTheme.purple)
                    }
                    Text(guide.currentLabel)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(step.kind == .run ? WatchTheme.purple : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Text(guide.remainingText(elapsed: elapsed, meters: meters))
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                if let here = guide.repeatPosition {
                    RepeatBar(rep: here.rep, repeats: here.repeats, share: guide.repeatShare(elapsed: elapsed, meters: meters), tint: WatchTheme.purple, height: 5)
                        .padding(.vertical, 2)
                } else {
                    ProgressView(value: guide.progress(elapsed: elapsed, meters: meters))
                        .tint(step.kind == .run ? WatchTheme.purple : .gray)
                }
                if let last = guide.lastEffort {
                    HStack(spacing: 4) {
                        if let pace = last.pace {
                            Image(systemName: icon(last.verdict))
                                .font(.system(size: 11, weight: .bold))
                            Text("Last \(pace.formatted)")
                                .foregroundStyle(color(last.verdict))
                        }
                        Spacer(minLength: 2)
                        if let next = guide.next {
                            Text("Next: \(next.lengthText)")
                                .foregroundStyle(Color.white.opacity(0.85))
                        }
                    }
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(color(last.verdict))
                } else if let pace = step.pace {
                    HStack(spacing: 4) {
                        Image(systemName: icon(feedback))
                            .font(.system(size: 11, weight: .bold))
                        Text(verbatim: "\(pace.formatted) /km")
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

/// Pick a route from the iPhone, or plan a loop right here.
struct WatchRoutesView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @AppStorage("watchMapPage") private var mapPage = true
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
                Toggle("Map with stats", isOn: $mapPage)
            } footer: {
                Text("A first page during runs: your time, distance, pace and heart rate over the map, with the route ahead.")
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
                    .rotationEffect(.degrees(status.arrowRotation))
                    .animation(.easeInOut(duration: 0.4), value: status.arrowRotation)
                    .foregroundStyle(status.isOffRoute ? Color.orange : WatchTheme.teal)
                    .frame(height: 60)
                if let meters = status.metersToNextTurn, !status.isOffRoute, !status.isApproaching, !status.isFinished {
                    Text(meters >= 1000 ? String(format: "%.1f km", locale: Locale.current, meters / 1000) : "\(GuidanceCue.rounded(meters)) m")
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
        if status.isOffRoute { return String(localized: "\(Int(status.metersFromRoute)) m from the route") }
        if status.isApproaching { return String(localized: "\(Int(status.metersFromRoute)) m away") }
        return status.nextTurn?.street.map { String(localized: "onto \($0)") }
    }
}

/// Live stats over a dimmed map that turns with the runner: the way they are running is always up. With a route, the stretch still
/// ahead is drawn bright, the part already run faint, and the next turn sits at the bottom.
private struct WatchMapRunView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @State private var camera: MapCameraPosition = WorkoutManager.isDemo ? .automatic : .userLocation(followsHeading: true, fallback: .automatic)
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var compass = Compass()

    var body: some View {
        ZStack {
            map
            // Darkens the map so the numbers stay readable in sunlight.
            LinearGradient(colors: [.black.opacity(0.75), .black.opacity(0.25), .black.opacity(0.25), .black.opacity(0.8)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            stats
        }
        .ignoresSafeArea(edges: .bottom)
        .onAppear { compass.start(); followRunner() }
        .onDisappear { compass.stop() }
        .onChange(of: scenePhase) { scenePhase == .active ? compass.start() : compass.stop() }
    }

    private var map: some View {
        Map(position: $camera, interactionModes: []) {
            if let route = workout.route {
                let (done, ahead) = split(route)
                if done.count > 1 {
                    MapPolyline(coordinates: done)
                        .stroke(WatchTheme.teal.opacity(0.35), lineWidth: 5)
                }
                if ahead.count > 1 {
                    MapPolyline(coordinates: ahead)
                        .stroke(WatchTheme.teal, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
            }
            // Straight to the route, while heading to it or off it.
            if let line = workout.guidance?.lineToTarget(from: workout.trail.last.map(GeoPoint.init)) {
                MapPolyline(coordinates: line.map(\.coordinate))
                    .stroke(WatchTheme.teal, style: StrokeStyle(lineWidth: 4, lineCap: .round, dash: [2, 7]))
            }
            if workout.trail.count > 1 {
                MapPolyline(coordinates: workout.trail)
                    .stroke(WatchTheme.blue.opacity(0.9), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if WorkoutManager.isDemo, let last = workout.trail.last {
                Annotation("", coordinate: last) { RunnerDot(compass: compass, mapHeading: mapHeading) }
            } else {
                UserAnnotation { _ in RunnerDot(compass: compass, mapHeading: mapHeading) }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls {}
        .onChange(of: workout.trail.count) { followRunner() }
        .onChange(of: workout.runningCourse) { followRunner() }
    }

    /// The direction that is up on the map: where the runner is going, or north until that is known.
    private var mapHeading: Double { workout.runningCourse ?? 0 }

    /// Turns the map the way the runner is going and zooms it to the stretch up to the next corner.
    /// The camera moves over a second, so with a fix each second it glides rather than jumps.
    private func followRunner() {
        guard let here = workout.trail.last else { return }
        let framing = MapFraming(runner: GeoPoint(here), course: mapHeading, guidance: workout.guidance)
        let next = MapCamera(centerCoordinate: framing.center.coordinate, distance: framing.cameraDistance, heading: mapHeading, pitch: 0)
        if WorkoutManager.isDemo { camera = .camera(next); return }
        withAnimation(.linear(duration: 1)) { camera = .camera(next) }
    }

    private var stats: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 0) {
                Text(RunFormat.duration(workout.elapsed))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(workout.phase == .paused ? Color.orange : Color.yellow)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    figure(RunFormat.kilometers(workout.distanceMeters), "KM", .white)
                    figure(RunFormat.pace(currentPace), "/KM", WatchTheme.teal)
                }
                if let guide = workout.sessionGuide, let step = guide.current {
                    stepChip(guide, step: step)
                }
                Spacer(minLength: 0)
                // One row, so the runner's dot just above it stays in sight.
                HStack(spacing: 8) {
                    if let status = workout.guidance {
                        turnChip(status)
                    }
                    HStack(spacing: 3) {
                        Text(workout.heartRate > 0 ? String(Int(workout.heartRate.rounded())) : "––")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Image(systemName: "heart.fill")
                            .font(.caption2)
                            .foregroundStyle(WatchTheme.heart)
                    }
                    .fixedSize()
                }
                .padding(.horizontal, 8)
            }
            .shadow(color: .black.opacity(0.6), radius: 2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 6)
        }
    }

    private var currentPace: Pace? {
        if let guide = workout.sessionGuide, guide.current?.pace != nil {
            return guide.stepPace(elapsed: workout.elapsed, meters: workout.distanceMeters)
        }
        return workout.pace
    }

    private func figure(_ value: String, _ unit: LocalizedStringKey, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(unit)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .opacity(0.8)
        }
        .foregroundStyle(color)
    }

    /// "2/6 Fast · 350 m left", so the map page also says where in the session the runner is.
    private func stepChip(_ guide: SessionGuide, step: WorkoutStep) -> some View {
        HStack(spacing: 5) {
            if let here = guide.repeatPosition {
                Text(verbatim: "\(here.rep)/\(here.repeats)").fontWeight(.heavy)
            }
            Text(guide.currentLabel)
            Text(guide.remainingText(elapsed: workout.elapsed, meters: workout.distanceMeters))
                .opacity(0.85)
        }
        .font(.system(size: 14, weight: .bold, design: .rounded))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(step.kind == .run ? WatchTheme.purple.opacity(0.85) : Color.gray.opacity(0.7), in: Capsule())
        .padding(.top, 2)
    }

    private func turnChip(_ status: GuidanceStatus) -> some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbolName)
                .font(.system(size: 16, weight: .bold))
                .rotationEffect(.degrees(status.arrowRotation))
            if let meters = status.metersToNextTurn, !status.isOffRoute, !status.isApproaching, !status.isFinished {
                Text(meters >= 1000 ? String(format: "%.1f km", locale: Locale.current, meters / 1000) : "\(GuidanceCue.rounded(meters)) m")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
            } else {
                Text(status.headline)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(status.isOffRoute ? Color.orange.opacity(0.85) : WatchTheme.teal.opacity(0.85), in: Capsule())
    }

    /// The route up to where the runner is, and from there to the finish.
    private func split(_ route: Route) -> (done: [CLLocationCoordinate2D], ahead: [CLLocationCoordinate2D]) {
        let coordinates = route.coordinates
        guard let progress = workout.guidance?.progressMeters, progress > 0, !(workout.guidance?.isApproaching ?? true) else {
            return ([], coordinates)
        }
        let index = route.cumulativeDistances.firstIndex { $0 >= progress } ?? coordinates.count - 1
        return (Array(coordinates[...index]), Array(coordinates[index...]))
    }
}

/// The runner on the map, with a beam that shows which way the Watch is held. At a corner the
/// runner turns until the beam lies on the route.
private struct RunnerDot: View {
    @ObservedObject var compass: Compass
    let mapHeading: Double

    var body: some View {
        ZStack {
            if let heading = compass.heading {
                Beam()
                    .fill(LinearGradient(colors: [Color(red: 0.6, green: 0.8, blue: 1), Color(red: 0.6, green: 0.8, blue: 1).opacity(0.1)], startPoint: .center, endPoint: .top))
                    .frame(width: 84, height: 84)
                    .rotationEffect(.degrees(heading - mapHeading))
            }
            Circle().fill(WatchTheme.blue).frame(width: 14, height: 14).overlay(Circle().stroke(.white, lineWidth: 2))
        }
        .frame(width: 84, height: 84)
        .allowsHitTesting(false)
    }

    /// A wedge from the middle up, 50 degrees wide.
    private struct Beam: Shape {
        func path(in rect: CGRect) -> Path {
            let middle = CGPoint(x: rect.midX, y: rect.midY)
            var path = Path()
            path.move(to: middle)
            path.addArc(center: middle, radius: rect.width / 2, startAngle: .degrees(-115), endAngle: .degrees(-65), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}

/// Shown for half a minute when it is time for a gel or a drink. Tap to hide.
private struct FuelCard: View {
    let dismiss: () -> Void

    var body: some View {
        Button(action: dismiss) {
            HStack(spacing: 8) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 18, weight: .bold))
                VStack(alignment: .leading, spacing: 0) {
                    Text("Time to fuel")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                    Text("Gel or drink, with water")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .opacity(0.85)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.orange, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .accessibilityHint("Hides this reminder")
    }
}

private struct LiveMetricsView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let guided = workout.sessionGuide != nil
            VStack(alignment: .leading, spacing: 0) {
                if let guide = workout.sessionGuide {
                    StepHeader(guide: guide, elapsed: workout.elapsed, meters: workout.distanceMeters)
                        .padding(.bottom, 2)
                }
                Text(RunFormat.duration(workout.elapsed))
                    .font(.system(size: guided ? 26 : 34, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(workout.phase == .paused ? Color.orange : Color.yellow)
                row(value: RunFormat.kilometers(workout.distanceMeters), unit: "KM", color: .white, size: guided ? 22 : 28)
                if let guide = workout.sessionGuide, guide.current?.pace != nil {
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

    private func row(value: String, unit: LocalizedStringKey, color: Color, size: CGFloat = 28) -> some View {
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
            if let guide = workout.sessionGuide, !guide.isFinished {
                control(title: "Next step", icon: "forward.end.fill", color: WatchTheme.purple) { workout.skipStep() }
            }
        }
    }

    private func control(title: LocalizedStringKey, icon: String, color: Color, action: @escaping () -> Void) -> some View {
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
                    Text(workout.sessionGuide?.isFinished == true ? String(localized: "\(session.title): all steps done") : session.title)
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
                Text(verbatim: "\(RunFormat.duration(workout.elapsed))  ·  \(RunFormat.pace(workout.pace)) /km")
                    .font(.system(.body, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if let review = workout.review {
                    WatchReview(review: review)
                        .padding(.top, 4)
                }
                if let effort = workout.effort {
                    EffortPicker(score: effort) { workout.setEffort($0) }
                        .padding(.top, 4)
                }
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

/// Every repeat with its pace, and what to do next time.
private struct WatchReview: View {
    let review: SessionReview

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: review.headline)
                .font(.system(size: 16, weight: .bold, design: .rounded))
            ForEach(Array(review.efforts.enumerated()), id: \.offset) { _, effort in
                HStack(spacing: 6) {
                    if effort.position.repeats > 1 {
                        Text(verbatim: "\(effort.position.rep)")
                            .foregroundStyle(.secondary)
                            .frame(width: 18, alignment: .trailing)
                    }
                    Text(verbatim: effort.step.label)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(verbatim: effort.pace?.formatted ?? "–")
                        .fontWeight(.semibold)
                    Image(systemName: icon(effort.verdict))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(effort.verdict == .tooFast || effort.verdict == .tooSlow ? Color.orange : WatchTheme.teal)
                        .frame(width: 16)
                }
                .font(.system(size: 14, design: .rounded))
                .monospacedDigit()
            }
            if let note = review.notes.first {
                Text(verbatim: note)
                    .font(.footnote)
            }
            if let tip = review.nextTime {
                Text("Next time")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.orange)
                Text(verbatim: tip)
                    .font(.footnote)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func icon(_ verdict: SessionGuide.PaceFeedback) -> String {
        switch verdict {
        case .onPace: return "checkmark"
        case .tooFast: return "hare.fill"
        case .tooSlow: return "tortoise.fill"
        case .none: return "minus"
        }
    }
}

/// The run's effort (1–10), estimated from heart rate and saved to Health for Training Load.
/// Minus and plus change it.
private struct EffortPicker: View {
    let score: Int
    let change: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Effort")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                Button { change(score - 1) } label: { Image(systemName: "minus") }
                    .buttonStyle(.bordered)
                    .frame(width: 40)
                    .disabled(score <= 1)
                VStack(spacing: 0) {
                    Text(verbatim: "\(score)")
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(verbatim: EffortScore.label(for: score))
                        .font(.caption2)
                        .foregroundStyle(WatchTheme.teal)
                }
                .frame(maxWidth: .infinity)
                Button { change(score + 1) } label: { Image(systemName: "plus") }
                    .buttonStyle(.bordered)
                    .frame(width: 40)
                    .disabled(score >= 10)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Effort"))
        .accessibilityValue(Text(verbatim: EffortScore.text(score)))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(score + 1)
            case .decrement: change(score - 1)
            @unknown default: break
            }
        }
    }
}
