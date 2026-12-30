import CoreLocation
import Foundation
import HealthKit
import RunTrackCore

/// Reads and writes runs in Apple Health, which is the app's record of every run,
/// whether it was recorded on the iPhone, on the Watch or by another app.
@MainActor
final class HealthService: ObservableObject {
    @Published private(set) var runs: [RunSummary] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?
    /// When the runs were last read without a problem, also when there were none.
    @Published private(set) var lastLoaded: Date?
    /// The same run found more than once (Watch, Strava, Runna...), merged into one in `runs`.
    @Published private(set) var duplicates: [DuplicateGroup] = []

    private let store = HKHealthStore()
    private var workoutsByID: [UUID: HKWorkout] = [:]

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    init() {
        if AppMode.isDemo {
            runs = DemoData.runs(now: Date())
            if AppMode.screen.hasPrefix("intervals"), runs.count > 1 {
                let run = runs[1], demo = DemoData.strides(start: run.startDate)
                runs[1] = RunSummary(id: run.id, startDate: run.startDate, duration: demo.seconds, distanceMeters: demo.meters, averageHeartRate: 154,
                                     activeEnergyKilocalories: 318, sourceName: run.sourceName)
            }
        }
    }

    private var shareTypes: Set<HKSampleType> {
        Set<HKSampleType>([HKObjectType.workoutType(), HKSeriesType.workoutRoute(), HKQuantityType(.distanceWalkingRunning)])
            .union(WorkoutEffort.shareTypes)
    }

    private var readTypes: Set<HKObjectType> {
        Set<HKObjectType>([
            HKObjectType.workoutType(), HKSeriesType.workoutRoute(),
            HKQuantityType(.distanceWalkingRunning), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned),
            HKCharacteristicType(.dateOfBirth),
        ]).union(WorkoutEffort.readTypes)
    }

    /// The runner's age from Health, when they allowed it. Used to estimate the maximum heart rate.
    var age: Int? {
        guard isAvailable, !AppMode.isDemo,
              let components = try? store.dateOfBirthComponents(), let birth = Calendar(identifier: .gregorian).date(from: components) else { return nil }
        return Calendar.current.dateComponents([.year], from: birth, to: Date()).year
    }

    func requestAuthorization() async {
        guard isAvailable, !AppMode.isDemo else { return }
        do {
            try await store.requestAuthorization(toShare: shareTypes, read: readTypes)
            WidgetUpdater.shared.watchForNewRuns()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Loads running workouts from every source, newest first.
    func reloadRuns() async {
        guard isAvailable, !AppMode.isDemo else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let workouts = try await Self.runningWorkouts(in: store)
            workoutsByID = Dictionary(workouts.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
            let merged = RunStats.mergeDuplicates(workouts.map(Self.summary))
            runs = merged.runs
            duplicates = merged.duplicates
            lastError = nil
            lastLoaded = Date()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The runs as the app shows them, for the widget update in the background.
    static func loadRuns(from store: HKHealthStore) async throws -> [RunSummary] {
        RunStats.mergeDuplicates(try await runningWorkouts(in: store).map(summary)).runs
    }

    private static func runningWorkouts(in store: HKHealthStore) async throws -> [HKWorkout] {
        try await HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForWorkouts(with: .running))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 1000
        ).result(for: store)
    }

    /// The GPS track of a run, or an empty list when it has none (for example a treadmill run).
    func route(for id: UUID) async -> [CLLocation] {
        if AppMode.isDemo, let run = runs.first(where: { $0.id == id }) {
            if AppMode.screen.hasPrefix("intervals") { return DemoData.strides(start: run.startDate).track }
            return DemoData.route(distanceMeters: run.distanceMeters, duration: run.duration, start: run.startDate)
        }
        // When several apps saved the run, the kept copy may lack the GPS track another one has.
        let copies = [id] + (duplicates.first { $0.kept.id == id }?.dropped.map(\.id) ?? [])
        for copy in copies {
            guard let workout = workoutsByID[copy] else { continue }
            let locations = await route(of: workout)
            if !locations.isEmpty { return locations }
        }
        return []
    }

    private func route(of workout: HKWorkout) async -> [CLLocation] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workoutRoute(HKQuery.predicateForObjects(from: workout))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        var locations: [CLLocation] = []
        do {
            for route in try await descriptor.result(for: store) {
                for try await location in HKWorkoutRouteQueryDescriptor(route).results(for: store) {
                    locations.append(location)
                }
            }
        } catch {
            lastError = error.localizedDescription
        }
        return locations
    }

    /// Heart rate readings taken during a run, oldest first.
    func heartRates(for id: UUID) async -> [HeartRateSample] {
        if AppMode.isDemo, let run = runs.first(where: { $0.id == id }) {
            return DemoData.heartRates(duration: run.duration, start: run.startDate, average: run.averageHeartRate ?? 150)
        }
        guard let workout = workoutsByID[id] else { return [] }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate))],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let unit = HKUnit.count().unitDivided(by: .minute())
        let samples = (try? await descriptor.result(for: store)) ?? []
        return samples.map { HeartRateSample(timestamp: $0.startDate, beatsPerMinute: $0.quantity.doubleValue(for: unit)) }
    }

    /// How the parts of a structured session went. Uses the steps RunTrack saved with the run;
    /// for other runs it finds the planned steps again in the GPS track, or fast parts that stand out
    /// from the rest. Nil for a plain run.
    func sessionReview(for run: RunSummary, session: PlannedSession?, track: [TrackPoint]? = nil, heartRates: [HeartRateSample]? = nil) async -> SessionReview? {
        if AppMode.isDemo {
            guard AppMode.screen.hasPrefix("intervals") else { return nil }
            return SessionReview(steps: DemoData.strides(start: run.startDate).steps, heartRates: heartRates ?? [])
        }
        let copies = [run.id] + (duplicates.first { $0.kept.id == run.id }?.dropped.map(\.id) ?? [])
        let saved = copies.lazy.map { self.savedSteps(for: $0) }.first { !$0.isEmpty }
        var beats = heartRates ?? []
        if heartRates == nil { beats = await self.heartRates(for: run.id) }
        if let saved { return SessionReview(steps: saved, heartRates: beats) }
        var points = track ?? []
        if track == nil { points = await route(for: run.id).map(\.trackPoint) }
        let planned = session?.steps ?? [], measured = run.distanceMeters
        return await Task.detached {
            if let steps = SessionReplay.steps(of: planned, in: points, measuredMeters: measured),
               let review = SessionReview(steps: steps, heartRates: beats, isEstimate: true) { return review }
            return FastParts.find(in: TrackProfile(track: points, measuredDistance: measured))
                .flatMap { SessionReview(steps: $0, heartRates: beats, isEstimate: true, isDetected: true) }
        }.value
    }

    /// The steps RunTrack marked in the workout while it was recorded.
    private func savedSteps(for id: UUID) -> [RecordedStep] {
        (workoutsByID[id]?.workoutEvents ?? [])
            .compactMap { ($0.metadata?[RecordedStep.metadataKey] as? String).flatMap(RecordedStep.decode) }
            .sorted { $0.start < $1.start }
    }

    /// The run's effort rating in Health (1–10), if it has one.
    func effort(for id: UUID) async -> WorkoutEffort.Rating? {
        if AppMode.isDemo { return WorkoutEffort.Rating(score: 6, source: .runTrack) }
        guard let workout = workoutsByID[id] else { return nil }
        return await WorkoutEffort.rating(of: workout, in: store)
    }

    /// What RunTrack estimates the run's effort to be, from its heart rate (or pace).
    func estimatedEffort(for run: RunSummary, heartRates: [HeartRateSample], maxHeartRate: Double?, thresholdPace: Double?) async -> Int? {
        let resting = AppMode.isDemo ? nil : await WorkoutEffort.restingHeartRate(in: store)
        return EffortScore.estimate(heartRates: heartRates, duration: run.duration, distanceMeters: run.distanceMeters,
                                    maxHeartRate: maxHeartRate ?? HeartRateLimits.estimatedMax(age: age, runs: runs),
                                    restingHeartRate: resting, thresholdPace: thresholdPace)
    }

    /// Saves the runner's effort rating with the run, replacing RunTrack's earlier one.
    func saveEffort(_ score: Int, for id: UUID) async throws {
        guard !AppMode.isDemo, let workout = workoutsByID[id] else { return }
        try await WorkoutEffort.save(score, for: workout, in: store)
    }

    /// Gives RunTrack's own runs of the last four weeks an effort rating when they have none, so
    /// Training Load counts them. Runs rated in the Fitness app keep their rating. Each run is
    /// looked at once.
    func rateRecentRuns(maxHeartRate: Double?, thresholdPace: Double?) async {
        guard WorkoutEffort.isSupported, isAvailable, !AppMode.isDemo, !isRating else { return }
        isRating = true
        defer { isRating = false }
        let key = "effortCheckedRuns"
        var checked = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let since = Date().addingTimeInterval(-28 * 86_400)
        let own = workoutsByID.values.filter {
            $0.startDate > since && $0.sourceRevision.source.bundleIdentifier.hasPrefix("com.neolyth.runtrack")
                && !checked.contains($0.uuid.uuidString)
                // The Watch rates its own runs; give its rating time to sync before stepping in.
                && ($0.sourceRevision.source.bundleIdentifier.hasSuffix("watchkitapp") ? $0.endDate < Date().addingTimeInterval(-30 * 60) : true)
        }
        for workout in own {
            if await WorkoutEffort.rating(of: workout, in: store) == nil {
                let run = Self.summary(for: workout)
                let beats = await heartRates(for: workout.uuid)
                guard let score = await estimatedEffort(for: run, heartRates: beats, maxHeartRate: maxHeartRate, thresholdPace: thresholdPace) else {
                    checked.insert(workout.uuid.uuidString)
                    continue
                }
                do {
                    try await WorkoutEffort.save(score, for: workout, in: store)
                } catch {
                    continue // Try again next time, for example once write access is given.
                }
            }
            checked.insert(workout.uuid.uuidString)
        }
        UserDefaults.standard.set(Array(checked), forKey: key)
    }

    private var isRating = false

    /// Saves a run recorded on this iPhone as a workout with its route.
    func saveRun(start: Date, end: Date, distanceMeters: Double, pauses: [DateInterval], locations: [CLLocation], steps: [RecordedStep] = []) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .running
        configuration.locationType = .outdoor

        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: start)

        var events: [HKWorkoutEvent] = []
        for pause in pauses {
            events.append(HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil))
            events.append(HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil))
        }
        events += steps.compactMap(\.workoutEvent)
        if !events.isEmpty {
            try await builder.addWorkoutEvents(events)
        }
        if distanceMeters > 0 {
            let distance = HKQuantitySample(
                type: HKQuantityType(.distanceWalkingRunning),
                quantity: HKQuantity(unit: .meter(), doubleValue: distanceMeters),
                start: start,
                end: end
            )
            try await builder.addSamples([distance])
        }
        try await builder.endCollection(at: end)
        guard let workout = try await builder.finishWorkout() else { return }

        if !locations.isEmpty {
            let routeBuilder = HKWorkoutRouteBuilder(healthStore: store, device: .local())
            try await routeBuilder.insertRouteData(locations)
            _ = try await routeBuilder.finishRoute(with: workout, metadata: nil)
        }
    }

    private static func summary(for workout: HKWorkout) -> RunSummary {
        let distance = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?
            .sumQuantity()?.doubleValue(for: .meter())
        let heartRate = workout.statistics(for: HKQuantityType(.heartRate))?
            .averageQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())
        return RunSummary(
            id: workout.uuid,
            startDate: workout.startDate,
            duration: workout.duration,
            distanceMeters: distance ?? 0,
            averageHeartRate: heartRate,
            activeEnergyKilocalories: energy,
            sourceName: workout.sourceRevision.source.name
        )
    }
}
