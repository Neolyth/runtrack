import CoreLocation
import Foundation
import RunTrackCore

/// The run being recorded on this iPhone.
@MainActor
final class RunSession: ObservableObject {
    @Published private(set) var tracker = RunTracker()
    @Published private(set) var now = Date()
    @Published private(set) var coordinates: [CLLocationCoordinate2D] = []
    @Published private(set) var locationDenied = false
    @Published private(set) var isSaving = false
    @Published var saveError: String?
    /// The planned route to follow, chosen before the run starts. During the run it is the route
    /// being followed, which changes when guidance starts elsewhere or finds a new way.
    @Published var route: Route? {
        didSet {
            // Paths for finding ways offline, downloaded while there is still a connection.
            if tracker.state == .idle, let route, !AppMode.isDemo {
                Task { await PathNetworkStore.shared.fetch(for: route) }
            }
        }
    }
    /// Where the runner is on the route, while following one.
    @Published private(set) var guidance: GuidanceStatus?
    /// The plan session being run, set before the run starts.
    @Published var plannedSession: PlannedSession?
    /// Follows the session's steps during the run.
    @Published private(set) var sessionGuide: SessionGuide?
    /// How the repeats of the finished run went.
    @Published private(set) var review: SessionReview?
    /// Set by a screen that wants the run screen opened (for example a session's Start button).
    @Published var presentRequested = false
    @Published var voiceOn = RouteVoice.isEnabled {
        didSet { RouteVoice.isEnabled = voiceOn; if !voiceOn { voice.stop() } }
    }

    private let location = LocationTracker()
    private var locations: [CLLocation] = []
    private var timer: Timer?
    private var guide: RouteGuide?
    private var guideRevision = 0
    private let voice = RouteVoice()
    private var coach: LiveCoach?
    private let live = RunActivityController()

    init() {
        locationDenied = Self.isDenied(location.authorizationStatus)
        location.onLocations = { [weak self] fixes in
            Task { @MainActor in self?.handle(fixes) }
        }
        location.onAuthorizationChange = { [weak self] status in
            Task { @MainActor in self?.locationDenied = Self.isDenied(status) }
        }
    }

    var state: RunTracker.State { tracker.state }
    var elapsed: Double { tracker.elapsed(at: now) }
    var pace: Pace? { tracker.averagePace(at: now) }

    func requestLocationPermission() {
        location.requestPermission()
    }

    /// Loads the coach's voice while the runner has not pressed Start yet.
    func warmUpVoice() {
        guard state == .idle || state == .finished else { return }
        voice.warmUp()
    }

    func start() {
        tracker = RunTracker()
        locations = []
        coordinates = []
        saveError = nil
        review = nil
        let date = Date()
        now = date
        tracker.start(at: date)
        if let route {
            let network = PathNetworkStore.shared.network(for: route)
            guide = RouteGuide(route: route, network: network)
            guideRevision = guide?.revision ?? 0
            guidance = guide?.status
            RunLog.shared.begin(route: guide?.plannedRoute, paths: network)
            if network == nil {
                Task {
                    guard let paths = await PathNetworkStore.shared.fetch(for: route) else { return }
                    self.guide?.attach(paths)
                    RunLog.shared.event("paths", ["attached": paths.nodeCount])
                }
            }
        } else {
            guide = nil
            guidance = nil
            RunLog.shared.begin(route: nil, paths: nil)
        }
        sessionGuide = plannedSession.map { SessionGuide(steps: $0.steps) }
        var coach = LiveCoach(session: plannedSession, maxHeartRate: CoachVoice.maxHeartRate, options: CoachVoice.options)
        voice.prepare()
        voice.coach(coach.start(guide: sessionGuide), goodFor: coach.cueLifetime)
        self.coach = coach
        location.start()
        startTimer()
        showOnLockScreen(at: date)
    }

    private func showOnLockScreen(at date: Date) {
        live.start(liveSnapshot(at: date), now: date)
        RunRemote.handler = { [weak self] paused in
            if paused { self?.pause() } else { self?.resume() }
        }
    }

    private func liveSnapshot(at date: Date) -> LiveRunSnapshot {
        LiveRunSnapshot(tracker: tracker, guide: sessionGuide, guidance: guidance, at: date)
    }

    /// Puts a made-up run on the lock screen, for the lock screen test and its screenshots.
    /// Returns what went wrong, if anything.
    func startDemoActivity() -> String? {
        loadDemoRun()
        showOnLockScreen(at: Date())
        return live.problem
    }

    /// Starts a plan session, with its route when one is attached.
    func prepare(_ planned: PlannedSession, route: Route?) {
        guard state == .idle || state == .finished else { return }
        if state == .finished { reset() }
        plannedSession = planned
        self.route = route
        presentRequested = true
    }

    /// Ends the current step of a guided session early.
    func skipStep() {
        guard var steps = sessionGuide else { return }
        steps.advance(elapsed: elapsed, meters: tracker.distanceMeters)
        sessionGuide = steps
        if let line = steps.isFinished ? LiveCoach.completeText : steps.current.map(LiveCoach.announcement) { voice.coach([line], newStep: true) }
    }

    func pause() {
        guard tracker.state == .running else { return }
        let date = Date()
        tracker.pause(at: date)
        live.update(liveSnapshot(at: date), now: date)
        RunLog.shared.event("pause")
    }

    func resume() {
        guard tracker.state == .paused else { return }
        let date = Date()
        tracker.resume(at: date)
        live.update(liveSnapshot(at: date), now: date)
        RunLog.shared.event("resume")
    }

    /// Stops recording and saves the run to Apple Health.
    func finish(savingTo health: HealthService) async {
        let end = Date()
        now = end
        tracker.finish(at: end)
        location.stop()
        timer?.invalidate()
        timer = nil
        voice.stop()
        RunRemote.handler = nil
        RunLog.shared.end(["meters": Int(tracker.distanceMeters), "seconds": Int(tracker.elapsed(at: end))])

        guard let start = tracker.startDate, tracker.distanceMeters > 0 || tracker.elapsed(at: end) >= 60 else {
            // Nothing worth keeping, for example an accidental tap.
            tracker = RunTracker()
            live.endAll()
            return
        }
        live.finish(liveSnapshot(at: end))
        sessionGuide?.closeOut(elapsed: tracker.elapsed(at: end), meters: tracker.distanceMeters, at: end)
        let steps = sessionGuide?.recorded ?? []
        review = SessionReview(steps: steps)
        isSaving = true
        defer { isSaving = false }
        do {
            try await health.saveRun(start: start, end: end, distanceMeters: tracker.distanceMeters, pauses: tracker.pauses, locations: locations, steps: steps)
            await health.reloadRuns()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Fills the session with a run in progress, for demo screenshots.
    func loadDemoRun() {
        let end = Date()
        let fixes = DemoData.route(distanceMeters: 6400, duration: 2050, start: end.addingTimeInterval(-2050))
        // Stop two thirds of the way round, so it looks like a run that is still going.
        let done = Array(fixes.prefix(fixes.count * 2 / 3))
        var demo = RunTracker()
        if let first = done.first { demo.start(at: first.timestamp) }
        for fix in done { demo.add(fix.trackPoint) }
        tracker = demo
        if AppMode.screen == "run-route" {
            let demoGuide = DemoRoutes.guideInProgress()
            route = demoGuide.guide.route
            guide = demoGuide.guide
            guidance = demoGuide.guide.status
            var routed = RunTracker()
            if let first = demoGuide.fixes.first { routed.start(at: first.timestamp) }
            for fix in demoGuide.fixes { routed.add(fix) }
            tracker = routed
            coordinates = demoGuide.fixes.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
            now = demoGuide.fixes.last?.timestamp ?? end
            return
        }
        locations = done
        coordinates = done.map(\.coordinate)
        now = done.last?.timestamp ?? end
    }

    /// Clears the finished run so a new one can start.
    func reset() {
        tracker = RunTracker()
        live.endAll()
        route = nil
        guide = nil
        guidance = nil
        plannedSession = nil
        sessionGuide = nil
        review = nil
        coach = nil
        coordinates = []
        locations = []
    }

    private func handle(_ fixes: [CLLocation]) {
        for fix in fixes {
            if tracker.add(fix.trackPoint) {
                locations.append(fix)
                coordinates.append(fix.coordinate)
            }
            if tracker.state == .running, var current = guide {
                let cues = current.update(with: fix.trackPoint)
                guide = current
                guidance = current.status
                if current.revision != guideRevision {
                    guideRevision = current.revision
                    route = current.route
                    RunLog.shared.route(current.route, reason: "changed")
                }
                // The coach says each kilometer itself, with the split.
                for cue in cues {
                    RunLog.shared.event("cue", ["cue": "\(cue)"])
                    if case .kilometer = cue, coach?.options.splits == true { continue }
                    voice.announce(cue)
                }
            }
            if tracker.state == .running { RunLog.shared.fix(fix, guidance: guide?.status) }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Once a second: the clock, the session's steps and what the coach has to say.
    private func tick() {
        now = Date()
        defer { live.update(liveSnapshot(at: now), now: now) }
        guard tracker.state == .running, var coach else { return }
        var changed = false
        if var steps = sessionGuide {
            changed = steps.update(elapsed: elapsed, meters: tracker.distanceMeters)
            sessionGuide = steps
        }
        let lines = coach.update(elapsed: elapsed, meters: tracker.distanceMeters, heartRate: nil, guide: sessionGuide, stepChanged: changed)
        voice.coach(lines, goodFor: coach.cueLifetime, newStep: changed)
        self.coach = coach
    }

    private static func isDenied(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }
}
