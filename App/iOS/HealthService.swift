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
    /// The same run found more than once (Watch, Strava, Runna...), merged into one in `runs`.
    @Published private(set) var duplicates: [DuplicateGroup] = []

    private let store = HKHealthStore()
    private var workoutsByID: [UUID: HKWorkout] = [:]

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    init() {
        if AppMode.isDemo {
            runs = DemoData.runs(now: Date())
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
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Loads running workouts from every source, newest first.
    func reloadRuns() async {
        guard isAvailable, !AppMode.isDemo else { return }
        isLoading = true
        defer { isLoading = false }
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForWorkouts(with: .running))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)],
            limit: 1000
        )
        do {
            let workouts = try await descriptor.result(for: store)
            workoutsByID = Dictionary(workouts.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
            let merged = RunStats.mergeDuplicates(workouts.map(Self.summary))
            runs = merged.runs
            duplicates = merged.duplicates
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// The GPS track of a run, or an empty list when it has none (for example a treadmill run).
    func route(for id: UUID) async -> [CLLocation] {
        if AppMode.isDemo, let run = runs.first(where: { $0.id == id }) {
            return DemoData.route(distanceMeters: run.distanceMeters, duration: run.duration, start: run.startDate)
        }
        guard let workout = workoutsByID[id] else { return [] }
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
    func saveRun(start: Date, end: Date, distanceMeters: Double, pauses: [DateInterval], locations: [CLLocation]) async throws {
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
