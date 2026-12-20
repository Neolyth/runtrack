import Foundation
import HealthKit
import RunTrackCore

/// Reads and saves the effort rating (1–10) of a workout in Apple Health.
///
/// Apple's Training Load counts only workouts that have one. Apple's Workout app rates its own
/// runs; a run recorded by another app needs that app to relate a `workoutEffortScore` sample to
/// it (iOS 18 / watchOS 11 and later). Older systems have no effort rating, so everything here
/// does nothing there.
enum WorkoutEffort {
    /// The rating a run has in Health, and who gave it.
    struct Rating: Equatable {
        enum Source: Equatable {
            /// Saved by RunTrack on the iPhone or Watch (estimated, or set by the runner in RunTrack).
            case runTrack
            /// Set by the runner in the Fitness app, or by another app.
            case other
            /// Apple's own estimate (Workout app recordings).
            case apple
        }

        var score: Int
        var source: Source
    }

    static var isSupported: Bool {
        if #available(iOS 18.0, watchOS 11.0, *) { return true }
        return false
    }

    static var shareTypes: Set<HKSampleType> {
        if #available(iOS 18.0, watchOS 11.0, *) { return [HKQuantityType(.workoutEffortScore)] }
        return []
    }

    static var readTypes: Set<HKObjectType> {
        if #available(iOS 18.0, watchOS 11.0, *) {
            return [HKQuantityType(.workoutEffortScore), HKQuantityType(.estimatedWorkoutEffortScore), HKQuantityType(.restingHeartRate)]
        }
        return [HKQuantityType(.restingHeartRate)]
    }

    /// The rating the workout has now: one set by the runner or an app wins over Apple's estimate.
    static func rating(of workout: HKWorkout, in store: HKHealthStore) async -> Rating? {
        guard #available(iOS 18.0, watchOS 11.0, *) else { return nil }
        let samples = await related(.workoutEffortScore, to: workout, in: store)
        if let latest = samples.max(by: { $0.endDate < $1.endDate }) {
            let score = Int(latest.quantity.doubleValue(for: .appleEffortScore()).rounded())
            let fromRunTrack = latest.sourceRevision.source.bundleIdentifier.hasPrefix("com.neolyth.runtrack")
            return Rating(score: score, source: fromRunTrack ? .runTrack : .other)
        }
        let estimates = await related(.estimatedWorkoutEffortScore, to: workout, in: store)
        if let latest = estimates.max(by: { $0.endDate < $1.endDate }) {
            return Rating(score: Int(latest.quantity.doubleValue(for: .appleEffortScore()).rounded()), source: .apple)
        }
        return nil
    }

    /// Saves the rating with the workout, replacing the one RunTrack saved before.
    static func save(_ score: Int, for workout: HKWorkout, in store: HKHealthStore) async throws {
        guard #available(iOS 18.0, watchOS 11.0, *) else { return }
        let type = HKQuantityType(.workoutEffortScore)
        let own = HKSource.default()
        let previous = await related(.workoutEffortScore, to: workout, in: store).filter { $0.sourceRevision.source == own }
        if !previous.isEmpty {
            try? await store.delete(previous)
        }
        let sample = HKQuantitySample(
            type: type,
            quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: Double(min(10, max(1, score)))),
            start: workout.startDate,
            end: workout.endDate
        )
        _ = try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
    }

    /// The runner's latest resting heart rate, when Health has one from the last month.
    static func restingHeartRate(in store: HKHealthStore) async -> Double? {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.restingHeartRate),
                                         predicate: HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-30 * 86_400), end: nil))],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )
        let unit = HKUnit.count().unitDivided(by: .minute())
        return (try? await descriptor.result(for: store))?.first?.quantity.doubleValue(for: unit)
    }

    @available(iOS 18.0, watchOS 11.0, *)
    private static func related(_ identifier: HKQuantityTypeIdentifier, to workout: HKWorkout, in store: HKHealthStore) async -> [HKQuantitySample] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(identifier),
                                         predicate: HKQuery.predicateForWorkoutEffortSamplesRelated(workout: workout, activity: nil))],
            sortDescriptors: []
        )
        return (try? await descriptor.result(for: store)) ?? []
    }
}

extension EffortScore {
    /// "6 · Moderate"
    static func text(_ score: Int) -> String { "\(score) · \(label(for: score))" }
}
