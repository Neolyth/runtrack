import Foundation

/// A running pace, stored as seconds per kilometer.
public struct Pace: Equatable, Sendable {
    public let secondsPerKilometer: Double

    public init(secondsPerKilometer: Double) {
        self.secondsPerKilometer = secondsPerKilometer
    }

    /// Pace for a distance covered in a duration, or nil when the distance is not positive.
    public init?(meters: Double, seconds: Double) {
        guard meters > 0, seconds >= 0 else { return nil }
        self.secondsPerKilometer = seconds / (meters / 1000)
    }

    /// "5:15" style, minutes and seconds per kilometer.
    public var formatted: String {
        let total = Int(secondsPerKilometer.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
