import Foundation
import HealthKit
import RunTrackCore

extension RecordedStep {
    /// The step as a segment of the workout in Apple Health, so it syncs to the iPhone with the run.
    var workoutEvent: HKWorkoutEvent? {
        guard let encoded, end > start else { return nil }
        return HKWorkoutEvent(type: .segment, dateInterval: DateInterval(start: start, end: end), metadata: [Self.metadataKey: encoded])
    }
}
