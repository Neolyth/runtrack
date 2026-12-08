import Foundation

/// One GPS fix recorded during a run.
public struct TrackPoint: Codable, Equatable, Sendable {
    public var timestamp: Date
    public var latitude: Double
    public var longitude: Double
    /// Meters above sea level.
    public var altitude: Double
    /// Radius of uncertainty in meters. Negative means the fix is invalid.
    public var horizontalAccuracy: Double

    public init(timestamp: Date, latitude: Double, longitude: Double, altitude: Double = 0, horizontalAccuracy: Double = 5) {
        self.timestamp = timestamp
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy
    }

    /// Great-circle distance in meters (haversine).
    public func distance(to other: TrackPoint) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = latitude * .pi / 180
        let lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return earthRadius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }
}
