import Foundation
import HealthKit
import RunTrackCore
import WatchConnectivity

/// Keeps the next two weeks of the training plan, sent by the iPhone. It is stored on
/// the Watch, so it is there on a run without the phone.
final class PlanReceiver: ObservableObject {
    @Published private(set) var plan: WatchPlan?
    /// Today's runs, so a session that was run shows as done, also without the iPhone.
    /// Kept on the Watch too, because Health cannot be read while the Watch is locked.
    @Published private var runs: [RunSummary] = []
    private static let storageKey = "watchPlan"
    private static let recordedKey = "watchRecordedRuns"
    private static let healthKey = "watchHealthRuns"
    private let store = HKHealthStore()

    init() {
        if WorkoutManager.isDemo {
            plan = Self.demoPlan()
            if UserDefaults.standard.string(forKey: "screen") == "done" {
                runs = [RunSummary(id: UUID(), startDate: Date(), duration: 2985, distanceMeters: 9120)]
            }
            return
        }
        runs = Self.savedRuns(Self.recordedKey) + Self.savedRuns(Self.healthKey)
        if let data = UserDefaults.standard.data(forKey: Self.storageKey) {
            plan = Self.decode(data)
        }
        // RouteSync is the app's one WatchConnectivity delegate; it passes the context on.
        RouteSync.shared.onContext.append { [weak self] context in self?.apply(context) }
        RouteSync.shared.activate()
        if WCSession.isSupported(), WCSession.default.activationState == .activated {
            apply(WCSession.default.receivedApplicationContext)
        }
    }

    var today: TodaysSession? { plan?.today(Date(), runs: runs) }
    var nextSession: PlannedSession? { plan?.next(after: Date()) }

    private func apply(_ context: [String: Any]) {
        guard let data = context["plan"] as? Data else { return }
        DispatchQueue.main.async {
            var decoded = data.isEmpty ? nil : Self.decode(data)
            var stored = data
            // The iPhone sends the plan before it has read the runs. Keep what it said last.
            if decoded != nil, decoded?.doneIDs == nil, let known = self.plan?.doneIDs {
                decoded?.doneIDs = known
                stored = decoded.flatMap(Self.encode) ?? data
            }
            UserDefaults.standard.set(stored, forKey: Self.storageKey)
            self.plan = decoded
        }
    }

    /// A run just recorded on this Watch. It counts at once, before Health or the iPhone know it.
    func add(_ run: RunSummary) {
        let recorded = Self.savedRuns(Self.recordedKey).filter { Calendar.current.isDateInToday($0.startDate) } + [run]
        Self.save(recorded, Self.recordedKey)
        runs = recorded + Self.savedRuns(Self.healthKey)
    }

    /// Reads today's runs from Health, which also has those recorded with other apps or the iPhone.
    func refreshRuns() {
        guard !WorkoutManager.isDemo, HKHealthStore.isHealthDataAvailable() else { return }
        // Also redraws the start screen when a new day has begun.
        runs = Self.savedRuns(Self.recordedKey) + Self.savedRuns(Self.healthKey)
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForWorkouts(with: .running),
            HKQuery.predicateForSamples(withStart: Calendar.current.startOfDay(for: Date()), end: nil),
        ])
        let query = HKSampleQuery(sampleType: .workoutType(), predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { [weak self] _, samples, _ in
            // Nil when the Watch is locked; then what is saved stays.
            guard let workouts = samples as? [HKWorkout] else { return }
            let found = workouts.map { workout in
                RunSummary(id: workout.uuid, startDate: workout.startDate, duration: workout.duration,
                           distanceMeters: workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?.sumQuantity()?.doubleValue(for: .meter()) ?? 0,
                           sourceName: workout.sourceRevision.source.name)
            }
            DispatchQueue.main.async {
                Self.save(found, Self.healthKey)
                self?.runs = Self.savedRuns(Self.recordedKey) + found
            }
        }
        store.execute(query)
    }

    private static func savedRuns(_ key: String) -> [RunSummary] {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([RunSummary].self, from: $0) } ?? []
    }

    private static func save(_ runs: [RunSummary], _ key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(runs), forKey: key)
    }

    private static func encode(_ plan: WatchPlan) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(plan)
    }

    private static func decode(_ data: Data) -> WatchPlan? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchPlan.self, from: data)
    }

    /// Cruise intervals today, for screenshots.
    static func demoPlan() -> WatchPlan {
        let today = Calendar.current.startOfDay(for: Date())
        let easy = PaceRange(fast: 342, slow: 380)
        let threshold = PaceRange(around: 296)
        var steps = [WorkoutStep(id: 0, kind: .warmup, label: String(localized: "Warm up"), meters: 2000, pace: easy)]
        for rep in 1...3 {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: String(localized: "Rep \(rep) of 3"), meters: 1600, pace: threshold))
            if rep < 3 { steps.append(WorkoutStep(id: steps.count, kind: .recover, label: String(localized: "Jog"), seconds: 90)) }
        }
        steps.append(WorkoutStep(id: steps.count, kind: .cooldown, label: String(localized: "Cool down"), meters: 1500, pace: easy))
        let session = PlannedSession(date: today, kind: .threshold, title: String(localized: "Cruise intervals"),
                                     summary: String(localized: "3 × 1.6 km at 4:51–5:01 /km, 1:30 jog between"),
                                     purpose: "", distanceKm: 9, steps: steps)
        let easyRun = PlannedSession(date: today.addingTimeInterval(2 * 86_400), kind: .easy, title: String(localized: "Easy run"),
                                     summary: "", purpose: "", distanceKm: 6, steps: [])
        return WatchPlan(goalTitle: String(localized: "City Half Marathon"), raceDate: today.addingTimeInterval(150 * 86_400), sessions: [session, easyRun])
    }
}
