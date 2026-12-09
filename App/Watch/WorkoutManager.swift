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
    /// The plan session being run, if the runner started one.
    @Published private(set) var plannedSession: PlannedSession?
    /// Follows the session's steps during the run.
    @Published private(set) var guide: SessionGuide?

    private var ticker: Timer?
    private var lastPaceAlert = Date.distantPast

    private let store = HKHealthStore()
    private let locationManager = CLLocationManager()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var routeBuilder: HKWorkoutRouteBuilder?

    /// Demo mode (launch argument `-demo YES`) shows a run in progress for screenshots.
    static let isDemo = UserDefaults.standard.bool(forKey: "demo")
    private var demoElapsed: Double = 0

    override init() {
        super.init()
        if Self.isDemo {
            switch UserDefaults.standard.string(forKey: "screen") ?? "" {
            case "live":
                phase = .running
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
                let session = PlanReceiver.demoPlan().sessions[0]
                plannedSession = session
                var guide = SessionGuide(steps: session.steps)
                guide.advance(elapsed: 700, meters: 2000)
                guide.advance(elapsed: 1080, meters: 3600)
                guide.advance(elapsed: 1170, meters: 3800)
                self.guide = guide
            case "summary":
                phase = .finished
                distanceMeters = 8310
                heartRate = 149
                activeEnergyKilocalories = 557
                finalElapsed = 2681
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

    func requestAuthorization() {
        guard !Self.isDemo else { return }
        locationManager.requestWhenInUseAuthorization()
        guard HKHealthStore.isHealthDataAvailable() else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKSeriesType.workoutRoute()]
        let read: Set<HKObjectType> = [
            HKQuantityType(.heartRate), HKQuantityType(.distanceWalkingRunning), HKQuantityType(.activeEnergyBurned),
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
        ]
        store.requestAuthorization(toShare: share, read: read) { _, _ in }
    }

    func start(_ planned: PlannedSession? = nil) {
        guard phase == .idle || phase == .finished else { return }
        plannedSession = planned
        guide = planned.map { SessionGuide(steps: $0.steps) }
        lastPaceAlert = .distantPast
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
            activeEnergyKilocalories = 0
            finalElapsed = 0
            errorMessage = nil

            let startDate = Date()
            session.startActivity(with: startDate)
            builder.beginCollection(withStart: startDate) { _, _ in }
            locationManager.startUpdatingLocation()
            phase = .running
            if guide != nil { startTicker() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func pause() {
        session?.pause()
    }

    func resume() {
        session?.resume()
    }

    /// Ends the current step of a guided session early.
    func skipStep() {
        guard var guide else { return }
        guide.advance(elapsed: elapsed, meters: distanceMeters)
        self.guide = guide
        WKInterfaceDevice.current().play(guide.isFinished ? .success : .click)
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
    }

    /// Once a second: move to the next step when this one is done, and tap the wrist
    /// when the pace is well off target.
    private func tick() {
        guard phase == .running, var guide else { return }
        let changed = guide.update(elapsed: elapsed, meters: distanceMeters)
        if changed {
            WKInterfaceDevice.current().play(guide.isFinished ? .success : .notification)
            lastPaceAlert = Date()
        } else if guide.current?.kind == .run, distanceMeters - guide.stepStartMeters >= 200,
                  Date().timeIntervalSince(lastPaceAlert) > 45 {
            switch guide.feedback(elapsed: elapsed, meters: distanceMeters) {
            case .tooFast:
                WKInterfaceDevice.current().play(.directionDown)
                lastPaceAlert = Date()
            case .tooSlow:
                WKInterfaceDevice.current().play(.directionUp)
                lastPaceAlert = Date()
            default:
                break
            }
        }
        self.guide = guide
    }

    func end() {
        guard let session, phase == .running || phase == .paused else { return }
        ticker?.invalidate()
        ticker = nil
        finalElapsed = builder?.elapsedTime ?? 0
        phase = .saving
        locationManager.stopUpdatingLocation()
        session.end()
    }

    /// Back to the start screen after the summary.
    func dismissSummary() {
        phase = .idle
        plannedSession = nil
        guide = nil
    }

    private func finishSaving(at date: Date) {
        guard let builder else { return }
        builder.endCollection(withEnd: date) { [weak self] _, _ in
            builder.finishWorkout { workout, error in
                guard let self else { return }
                let complete = {
                    DispatchQueue.main.async {
                        if let error { self.errorMessage = error.localizedDescription }
                        self.session = nil
                        self.builder = nil
                        self.routeBuilder = nil
                        self.phase = .finished
                    }
                }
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
            case .running: if self.phase == .paused || self.phase == .running { self.phase = .running }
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
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
