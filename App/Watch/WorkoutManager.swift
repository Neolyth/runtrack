import CoreLocation
import Foundation
import HealthKit
import RunTrackCore
import WatchKit

/// Records a run on the Watch on its own: heart rate, distance, energy and GPS route.
/// The finished workout is saved to Apple Health, which syncs it to the iPhone.
final class WorkoutManager: NSObject, ObservableObject {
    enum Phase: Equatable { case idle, running, paused, saving, finished }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var distanceMeters: Double = 0
    @Published private(set) var heartRate: Double = 0
    @Published private(set) var activeEnergyKilocalories: Double = 0
    /// Moving time of the finished run, kept for the summary screen.
    @Published private(set) var finalElapsed: Double = 0
    @Published private(set) var errorMessage: String?
    /// The planned route to follow, chosen before the run starts. During the run it is the route
    /// being followed, which changes when guidance starts elsewhere or finds a new way.
    @Published var route: Route? {
        didSet {
            // The iPhone usually sent the paths around the route already; if not, get them while online.
            if phase == .idle || phase == .finished, let route, !Self.isDemo {
                Task { await PathNetworkStore.shared.fetch(for: route) }
            }
        }
    }
    /// Where the runner is on the route, while following one.
    @Published private(set) var guidance: GuidanceStatus?
    /// The path run so far, for the map.
    @Published private(set) var trail: [CLLocationCoordinate2D] = []
    /// The direction the runner is moving in, in compass degrees, smoothed so the map turns calmly.
    @Published private(set) var runningCourse: Double?
    private var courseAnchor: CLLocation?
    /// The plan session being run, if the runner started one.
    @Published private(set) var plannedSession: PlannedSession?
    /// Follows the session's steps during the run.
    @Published private(set) var sessionGuide: SessionGuide?
    /// How the repeats went, for the summary screen.
    @Published private(set) var review: SessionReview?
    /// Set when the coach says it is time for a gel or a drink, so the run screen shows it for a while.
    @Published private(set) var fuelAlert: Date?
    /// How hard the finished run was (1–10), estimated from heart rate and saved with it to Health
    /// so it counts towards Training Load. The runner can change it on the summary screen.
    @Published private(set) var effort: Int?
    @Published var voiceOn = RouteVoice.isEnabled {
        didSet { RouteVoice.isEnabled = voiceOn; if !voiceOn { voice.stop() } }
    }

    /// Called with every run that was saved, so the plan can mark the day's session as done.
    var onRunSaved: ((RunSummary) -> Void)?

    private let store = HKHealthStore()
    private let locationManager = CLLocationManager()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?
    private var guide: RouteGuide?
    private var guideRevision = 0
    private var ticker: Timer?
    private let voice = RouteVoice()
    private var coach: LiveCoach?
    /// The coach's opening words, held until the workout is running.
    private var opening: (lines: [String], goodFor: Double)?
    private var maxHeartRate: Double?
    /// Heart rate readings of the run, for the effort estimate.
    private var heartSamples: [HeartRateSample] = []
    private var finishedWorkout: HKWorkout?
    private var effortSave: Task<Void, Never>?

    /// Demo mode (launch argument `-demo YES`) shows a run in progress for screenshots.
    static let isDemo = UserDefaults.standard.bool(forKey: "demo")
    private var demoElapsed: Double = 0

    override init() {
        super.init()
        if Self.isDemo {
            switch UserDefaults.standard.string(forKey: "screen") ?? "" {
            case "live", "fuel":
                phase = .running
                if UserDefaults.standard.string(forKey: "screen") == "fuel" { fuelAlert = Date().addingTimeInterval(86_400) }
                distanceMeters = 4230
                heartRate = 152
                activeEnergyKilocalories = 284
                demoElapsed = 1382
            case "guided":
                phase = .running
                distanceMeters = 4290
                heartRate = 163
                activeEnergyKilocalories = 290
                demoElapsed = 1316
                let planned = PlanReceiver.demoPlan().sessions[0]
                plannedSession = planned
                var steps = SessionGuide(steps: planned.steps)
                steps.advance(elapsed: 700, meters: 2000)
                steps.advance(elapsed: 1080, meters: 3600)
                steps.advance(elapsed: 1170, meters: 3800)
                sessionGuide = steps
            case "nav", "map":
                let demo = DemoRoutes.guideInProgress()
                phase = .running
                route = demo.guide.route
                guide = demo.guide
                guidance = demo.guide.status
                trail = demo.fixes.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                if let last = demo.fixes.last, let before = demo.fixes.dropLast(3).last {
                    runningCourse = before.geoPoint.bearing(to: last.geoPoint)
                }
                distanceMeters = demo.guide.status.progressMeters
                heartRate = 148
                demoElapsed = demo.guide.status.progressMeters / 3
            case "recover":
                phase = .running
                distanceMeters = 3680
                heartRate = 158
                demoElapsed = 1215
                let planned = PlanReceiver.demoPlan().sessions[0]
                plannedSession = planned
                var steps = SessionGuide(steps: planned.steps)
                steps.advance(elapsed: 700, meters: 2000)
                steps.advance(elapsed: 1175, meters: 3600)
                sessionGuide = steps
            case "review":
                phase = .finished
                distanceMeters = 9120
                heartRate = 149
                finalElapsed = 2985
                effort = 7
                let planned = PlanReceiver.demoPlan().sessions[0]
                plannedSession = planned
                var steps = SessionGuide(steps: planned.steps)
                var t = 0.0, m = 0.0
                for (seconds, meters) in [(710.0, 2000.0), (456, 1600), (90, 200), (472, 1600), (90, 200), (498, 1600), (540, 1500)] {
                    t += seconds
                    m += meters
                    steps.advance(elapsed: t, meters: m)
                }
                sessionGuide = steps
                review = SessionReview(steps: steps.recorded)
            case "summary":
                phase = .finished
                distanceMeters = 8310
                heartRate = 149
                activeEnergyKilocalories = 557
                finalElapsed = 2681
                effort = 6
            default:
                break
            }
        }
        locationManager.delegate = self
        locationManager.activityType = .fitness
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
    }

    /// Moving time so far. Read it from a view that refreshes every second.
    var elapsed: Double {
        switch phase {
        case .running, .paused: return builder?.elapsedTime ?? demoElapsed
        case .saving, .finished: return finalElapsed
        case .idle: return 0
        }
    }

    var pace: Pace? {
        guard distanceMeters >= 10 else { return nil }
        return Pace(meters: distanceMeters, seconds: elapsed)
    }

    /// Loads the coach's voice while the runner is still on the start screen.
    func warmUpVoice() {
        guard !Self.isDemo, phase == .idle || phase == .finished else { return }
        voice.warmUp()
    }

    func requestAuthorization() {
        guard !Self.isDemo else { return }
        locationManager.requestWhenInUseAuthorization()
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share = Set<HKSampleType>([HKObjectType.workoutType(), HKSeriesType.workoutRoute()]).union(WorkoutEffort.shareTypes)
        let read: Set<HKObjectType> = Set<HKObjectType>([
            HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.activeEnergyBurned),
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKCharacteristicType(.dateOfBirth),
        ]).union(WorkoutEffort.readTypes)
        store.requestAuthorization(toShare: share, read: read) { _, _ in }
    }

    /// Starts recording. With a plan session, its steps are guided and the coach talks the runner through them.
    func start(_ planned: PlannedSession? = nil, maxHeartRate: Double? = nil, voiceOptions: LiveCoach.Options? = nil) {
        guard phase == .idle || phase == .finished else { return }
        plannedSession = planned
        sessionGuide = planned.map { SessionGuide(steps: $0.steps) }
        review = nil
        coach = LiveCoach(session: planned, maxHeartRate: maxHeartRate, options: voiceOptions ?? LiveCoach.Options())
        self.maxHeartRate = maxHeartRate
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor

        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder
            routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: nil)

            distanceMeters = 0
            heartRate = 0
            heartSamples = []
            effort = nil
            finishedWorkout = nil
            trail = []
            runningCourse = nil
            courseAnchor = nil
            voice.prepare()
            if let route {
                let network = PathNetworkStore.shared.network(for: route)
                guide = RouteGuide(route: route, network: network)
                guideRevision = guide?.revision ?? 0
                guidance = guide?.status
                RunLog.shared.begin(route: guide?.plannedRoute, paths: network)
                if network == nil {
                    Task {
                        guard let paths = await PathNetworkStore.shared.fetch(for: route) else { return }
                        DispatchQueue.main.async {
                            self.guide?.attach(paths)
                            RunLog.shared.event("paths", ["attached": paths.nodeCount])
                        }
                    }
                }
            } else {
                guide = nil
                guidance = nil
                RunLog.shared.begin(route: nil, paths: nil)
            }
            activeEnergyKilocalories = 0
            finalElapsed = 0
            errorMessage = nil

            let startDate = Date()
            session.startActivity(with: startDate)
            builder.beginCollection(withStart: startDate) { _, _ in }
            locationManager.startUpdatingLocation()
            phase = .running
            if var coach {
                let lines = coach.start(guide: sessionGuide)
                opening = (lines, coach.cueLifetime)
                self.coach = coach
                // Audio with the wrist down is allowed only once the workout runs, moments from now.
                // Don't wait for that word for long.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.sayOpening() }
            }
            startTicker()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func sayOpening() {
        guard let opening else { return }
        self.opening = nil
        guard phase == .running || phase == .paused else { return }
        if !opening.lines.isEmpty { WKInterfaceDevice.current().play(.notification) }
        voice.coach(opening.lines, goodFor: opening.goodFor)
    }

    func pause() {
        session?.pause()
        RunLog.shared.event("pause")
    }

    func resume() {
        session?.resume()
        RunLog.shared.event("resume")
    }

    /// Ends the current step of a guided session early.
    func skipStep() {
        guard var steps = sessionGuide else { return }
        steps.advance(elapsed: elapsed, meters: distanceMeters)
        sessionGuide = steps
        saveLastStep()
        WKInterfaceDevice.current().play(steps.isFinished ? .success : .click)
        if coach?.options.steps ?? true, let line = steps.isFinished ? LiveCoach.completeText : steps.current.map(LiveCoach.announcement) {
            opening = nil
            voice.coach([line], newStep: true)
        }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Once a second: move to the next step when this one is done and let the coach speak.
    /// The wrist is tapped for pace only when the coach says something about it.
    private func tick() {
        guard phase == .running else { return }
        var changed = false
        if var steps = sessionGuide {
            changed = steps.update(elapsed: elapsed, meters: distanceMeters)
            if changed {
                WKInterfaceDevice.current().play(steps.isFinished ? .success : .notification)
                RunLog.shared.event("tap", ["why": "step"])
            }
            sessionGuide = steps
            if changed { saveLastStep() }
        }
        if var coach {
            let fuelBefore = coach.fuelCues
            // The step change already tapped the wrist, so the coach only speaks.
            let lines = coach.update(elapsed: elapsed, meters: distanceMeters, heartRate: heartRate > 0 ? heartRate : nil,
                                     guide: sessionGuide, stepChanged: changed)
            voice.coach(lines, goodFor: coach.cueLifetime, newStep: changed)
            if let advice = coach.paceAdvice {
                WKInterfaceDevice.current().play(advice == .easeOff ? .directionDown : .directionUp)
                RunLog.shared.event("tap", ["why": advice == .easeOff ? "too fast" : "too slow"])
            }
            if coach.fuelCues > fuelBefore {
                // Without earbuds the runner only feels this, so it gets its own tap and a card on screen.
                WKInterfaceDevice.current().play(.notification)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { WKInterfaceDevice.current().play(.notification) }
                fuelAlert = Date()
                RunLog.shared.event("fuel", ["count": coach.fuelCues])
            }
            self.coach = coach
        }
        if let shown = fuelAlert, Date().timeIntervalSince(shown) > 30 { fuelAlert = nil }
    }

    /// Marks the step just finished in the workout, so the iPhone can show every repeat.
    private func saveLastStep() {
        guard let event = sessionGuide?.recorded.last?.workoutEvent, let builder else { return }
        builder.addWorkoutEvents([event]) { _, error in
            if let error { RunLog.shared.event("step", ["error": error.localizedDescription]) }
        }
    }

    /// Hides the fuel card.
    func dismissFuelAlert() { fuelAlert = nil }

    func end() {
        guard let session, phase == .running || phase == .paused else { return }
        ticker?.invalidate()
        ticker = nil
        finalElapsed = builder?.elapsedTime ?? 0
        if var steps = sessionGuide {
            let before = steps.recorded.count
            steps.closeOut(elapsed: finalElapsed, meters: distanceMeters)
            sessionGuide = steps
            if steps.recorded.count > before { saveLastStep() }
            review = SessionReview(steps: steps.recorded, heartRates: heartSamples)
        }
        phase = .saving
        locationManager.stopUpdatingLocation()
        opening = nil
        voice.stop()
        // The log goes to the iPhone, where it can be shared from Settings.
        if let log = RunLog.shared.end(["meters": Int(distanceMeters), "seconds": Int(finalElapsed)]) {
            RouteSync.shared.sendRunLog(log)
        }
        session.end()
    }

    /// The runner's own rating, from the summary screen. Saved a moment later, so a few taps make one save.
    func setEffort(_ score: Int) {
        let score = min(10, max(1, score))
        guard score != effort else { return }
        effort = score
        guard let workout = finishedWorkout else { return }
        effortSave?.cancel()
        effortSave = Task { [store] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            try? await WorkoutEffort.save(score, for: workout, in: store)
        }
    }

    /// Estimates how hard the run was and saves it with the workout.
    private func rateEffort(of workout: HKWorkout) {
        guard WorkoutEffort.isSupported else { return }
        Task { @MainActor [store] in
            let resting = await WorkoutEffort.restingHeartRate(in: store)
            let age = (try? store.dateOfBirthComponents()).flatMap { Calendar(identifier: .gregorian).date(from: $0) }
                .flatMap { Calendar.current.dateComponents([.year], from: $0, to: Date()).year }
            let maximum = maxHeartRate ?? HeartRateLimits.estimatedMax(age: age, runs: [])
            guard let score = EffortScore.estimate(heartRates: heartSamples, duration: workout.duration, distanceMeters: distanceMeters,
                                                   maxHeartRate: maximum, restingHeartRate: resting) else { return }
            finishedWorkout = workout
            effort = score
            do {
                try await WorkoutEffort.save(score, for: workout, in: store)
            } catch {
                RunLog.shared.event("effort", ["error": error.localizedDescription])
            }
        }
    }

    /// Back to the start screen after the summary.
    func dismissSummary() {
        phase = .idle
        route = nil
        guide = nil
        guidance = nil
        trail = []
        runningCourse = nil
        courseAnchor = nil
        plannedSession = nil
        sessionGuide = nil
        review = nil
        coach = nil
        fuelAlert = nil
    }

    private func finishSaving(at date: Date) {
        guard let builder else { return }
        builder.endCollection(withEnd: date) { [weak self] _, _ in
            builder.finishWorkout { workout, error in
                guard let self else { return }
                let complete = {
                    DispatchQueue.main.async {
                        if let error {
                            self.errorMessage = error.localizedDescription
                        } else {
                            // On a locked Watch there is no workout yet, but Health still saves it.
                            self.onRunSaved?(RunSummary(id: workout?.uuid ?? UUID(), startDate: workout?.startDate ?? date.addingTimeInterval(-self.finalElapsed),
                                                        duration: self.finalElapsed, distanceMeters: self.distanceMeters, sourceName: "RunTrack"))
                        }
                        self.session = nil
                        self.builder = nil
                        self.routeBuilder = nil
                        self.phase = .finished
                    }
                }
                if let workout { self.rateEffort(of: workout) }
                if let workout, let routeBuilder = self.routeBuilder {
                    // Fails harmlessly when no GPS fix was recorded, for example indoors.
                    routeBuilder.finishRoute(with: workout, metadata: nil) { _, _ in complete() }
                } else {
                    complete()
                }
            }
        }
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        DispatchQueue.main.async {
            switch toState {
            case .running:
                if self.phase == .paused || self.phase == .running { self.phase = .running }
                RunLog.shared.event("workout", ["running": true])
                self.sayOpening()
            case .paused: if self.phase == .running { self.phase = .paused }
            default: break
            }
        }
        if toState == .ended {
            finishSaving(at: date)
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async { self.errorMessage = error.localizedDescription }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        for type in collectedTypes {
            guard let quantityType = type as? HKQuantityType, let statistics = workoutBuilder.statistics(for: quantityType) else { continue }
            DispatchQueue.main.async {
                switch quantityType {
                case HKQuantityType(.heartRate):
                    let unit = HKUnit.count().unitDivided(by: .minute())
                    self.heartRate = statistics.mostRecentQuantity()?.doubleValue(for: unit) ?? self.heartRate
                    if self.heartRate > 0 { self.heartSamples.append(HeartRateSample(timestamp: Date(), beatsPerMinute: self.heartRate)) }
                case HKQuantityType(.distanceWalkingRunning):
                    self.distanceMeters = statistics.sumQuantity()?.doubleValue(for: .meter()) ?? self.distanceMeters
                case HKQuantityType(.activeEnergyBurned):
                    self.activeEnergyKilocalories = statistics.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? self.activeEnergyKilocalories
                default:
                    break
                }
            }
        }
    }
}

extension WorkoutManager: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let usable = locations.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 50 }
        guard !usable.isEmpty else { return }
        routeBuilder?.insertRouteData(usable) { _, _ in }
        DispatchQueue.main.async { self.follow(usable) }
    }

    /// Moves along the planned route and speaks what comes next.
    private func follow(_ fixes: [CLLocation]) {
        trail += fixes.map(\.coordinate)
        fixes.forEach(updateCourse)
        guard phase == .running else { return }
        guard var current = guide else {
            for fix in fixes { RunLog.shared.fix(fix, guidance: nil) }
            return
        }
        for fix in fixes {
            let point = TrackPoint(timestamp: fix.timestamp, latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude,
                                   altitude: fix.altitude, horizontalAccuracy: fix.horizontalAccuracy)
            for cue in current.update(with: point) {
                RunLog.shared.event("cue", ["cue": "\(cue)"])
                // The coach says each kilometer itself, with the split.
                if case .kilometer = cue, coach?.options.splits == true { continue }
                voice.announce(cue)
            }
            RunLog.shared.fix(fix, guidance: current.status)
        }
        guide = current
        guidance = current.status
        if current.revision != guideRevision {
            guideRevision = current.revision
            route = current.route
            RunLog.shared.route(current.route, reason: "changed")
        }
    }

    /// Moves the smoothed running direction a quarter of the way towards each new reading, so a
    /// turn swings the map round over a few seconds and GPS jitter does not shake it. Standing
    /// still keeps the last direction.
    private func updateCourse(_ fix: CLLocation) {
        var reading: Double?
        if fix.course >= 0, fix.speed >= 1.2, fix.courseAccuracy >= 0, fix.courseAccuracy <= 45 {
            reading = fix.course
        } else if let anchor = courseAnchor, fix.distance(from: anchor) >= 12 {
            reading = GeoPoint(anchor.coordinate).bearing(to: GeoPoint(fix.coordinate))
        }
        if courseAnchor.map({ fix.distance(from: $0) >= 12 }) ?? true { courseAnchor = fix }
        guard let reading else { return }
        guard let current = runningCourse else { runningCourse = reading; return }
        let change = remainder(reading - current, 360)
        var next = current + 0.25 * change
        if next < 0 { next += 360 }
        if next >= 360 { next -= 360 }
        runningCourse = next
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
