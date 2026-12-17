import Foundation

/// A rectangle of latitude and longitude, to skip runs that cannot touch a segment.
public struct GeoBounds: Codable, Equatable, Sendable {
    public var minLatitude: Double
    public var maxLatitude: Double
    public var minLongitude: Double
    public var maxLongitude: Double

    public init?(_ points: [GeoPoint]) {
        guard let first = points.first else { return nil }
        minLatitude = first.latitude; maxLatitude = first.latitude
        minLongitude = first.longitude; maxLongitude = first.longitude
        for p in points {
            minLatitude = min(minLatitude, p.latitude); maxLatitude = max(maxLatitude, p.latitude)
            minLongitude = min(minLongitude, p.longitude); maxLongitude = max(maxLongitude, p.longitude)
        }
    }

    /// The same rectangle grown by about `meters` on every side.
    public func expanded(by meters: Double) -> GeoBounds {
        var copy = self
        let dLat = meters / 111_195
        let dLon = meters / (111_195 * max(0.01, cos((minLatitude + maxLatitude) / 2 * .pi / 180)))
        copy.minLatitude -= dLat; copy.maxLatitude += dLat
        copy.minLongitude -= dLon; copy.maxLongitude += dLon
        return copy
    }

    public func contains(_ p: GeoPoint) -> Bool {
        p.latitude >= minLatitude && p.latitude <= maxLatitude && p.longitude >= minLongitude && p.longitude <= maxLongitude
    }

    public func intersects(_ other: GeoBounds) -> Bool {
        minLatitude <= other.maxLatitude && other.minLatitude <= maxLatitude
            && minLongitude <= other.maxLongitude && other.minLongitude <= maxLongitude
    }
}

/// A stretch of road or trail the runner gets timed on every time they run it, like a
/// Strava segment: a climb the app found, a stretch the runner picked, or a whole saved route.
public struct Segment: Codable, Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Found by the app: a real climb in one of the runs.
        case climb
        /// Picked by the runner from one of their runs.
        case custom
        /// A route saved in the Routes tab, start to finish.
        case route
    }

    public var id: UUID
    public var name: String
    public var kind: Kind
    /// The line to follow, one point about every 20 m.
    public var points: [GeoPoint]
    public var distanceMeters: Double
    public var gainMeters: Double
    /// Average grade from start to end, 0.05 = 5 %.
    public var grade: Double
    public var createdAt: Date
    /// The saved route this segment is made from.
    public var routeID: UUID?

    public init(id: UUID = UUID(), name: String, kind: Kind, points: [GeoPoint], distanceMeters: Double, gainMeters: Double, grade: Double, createdAt: Date = Date(), routeID: UUID? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.points = points
        self.distanceMeters = distanceMeters
        self.gainMeters = gainMeters
        self.grade = grade
        self.createdAt = createdAt
        self.routeID = routeID
    }

    public var start: GeoPoint? { points.first }
    public var end: GeoPoint? { points.last }
    public var bounds: GeoBounds? { GeoBounds(points) }

    /// The stretch of a run between two distances.
    public static func from(_ profile: TrackProfile, start: Double, end: Double, name: String, kind: Kind) -> Segment? {
        guard end - start >= 100, profile.distances.count > 1 else { return nil }
        let points = stride(from: start, through: end, by: 20).map { profile.point(atDistance: $0) } + [profile.point(atDistance: end)]
        let rise = profile.elevation(atDistance: end) - profile.elevation(atDistance: start)
        let i = profile.index(atDistance: start), j = min(profile.elevations.count - 1, profile.index(atDistance: end) + 1)
        let gain = TrackProfile.gain(Array(profile.elevations[i...j]))
        return Segment(name: name, kind: kind, points: points, distanceMeters: end - start, gainMeters: gain, grade: rise / (end - start))
    }

    /// A saved route, start to finish.
    public static func from(_ route: Route) -> Segment? {
        guard route.points.count > 1, route.distanceMeters >= 200 else { return nil }
        let distances = route.cumulativeDistances
        var points: [GeoPoint] = []
        var i = 0
        for target in stride(from: 0, through: route.distanceMeters, by: 20) {
            while i < distances.count - 2, distances[i + 1] < target { i += 1 }
            let a = route.points[i].geoPoint, b = route.points[i + 1].geoPoint
            let span = distances[i + 1] - distances[i]
            let f = span > 0 ? min(1, max(0, (target - distances[i]) / span)) : 0
            points.append(GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f))
        }
        if let last = route.points.last?.geoPoint, points.last != last { points.append(last) }
        let first = route.points.first?.elevation, last = route.points.last?.elevation
        let grade = (first != nil && last != nil) ? (last! - first!) / route.distanceMeters : 0
        return Segment(name: route.name, kind: .route, points: points, distanceMeters: route.distanceMeters, gainMeters: route.ascentMeters, grade: grade, createdAt: route.createdAt, routeID: route.id)
    }

    /// Two segments are the same when they start and end in the same places and are about as long.
    public func isSame(as other: Segment, tolerance: Double = 60) -> Bool {
        guard let s1 = start, let e1 = end, let s2 = other.start, let e2 = other.end else { return false }
        return s1.distance(to: s2) < tolerance && e1.distance(to: e2) < tolerance
            && abs(distanceMeters - other.distanceMeters) < max(tolerance, distanceMeters * 0.15)
    }
}

extension TrackProfile {
    public func point(atDistance meters: Double) -> GeoPoint {
        let i = index(atDistance: meters)
        guard i < points.count - 1 else { return points[i] }
        let span = distances[i + 1] - distances[i]
        let f = span > 0 ? min(1, max(0, (meters - distances[i]) / span)) : 0
        let a = points[i], b = points[i + 1]
        return GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f)
    }

    public func elevation(atDistance meters: Double) -> Double {
        let i = index(atDistance: meters)
        guard i < elevations.count - 1 else { return elevations[i] }
        let span = distances[i + 1] - distances[i]
        let f = span > 0 ? min(1, max(0, (meters - distances[i]) / span)) : 0
        return elevations[i] + (elevations[i + 1] - elevations[i]) * f
    }

    public var bounds: GeoBounds? { GeoBounds(points) }

    // MARK: Climbs

    /// The real climbs in the run: at least 300 m long, 15 m of height and 3 % on average.
    /// Dips of up to 5 m along the way do not end a climb.
    public func climbs(minLength: Double = 300, minGain: Double = 15, minGrade: Double = 0.03) -> [(start: Double, end: Double)] {
        guard elevations.count > 2 else { return [] }
        var result: [(Double, Double)] = []
        var low = 0, high = 0
        func close() {
            // Leave out flat ground before the climb starts and after the top is reached.
            var a = low, b = high
            while a < b, elevations[a + 1] <= elevations[low] + 1 { a += 1 }
            while b > a, elevations[b - 1] >= elevations[high] - 1 { b -= 1 }
            let length = distances[b] - distances[a]
            let rise = elevations[b] - elevations[a]
            if length >= minLength, rise >= minGain, rise / length >= minGrade { result.append((distances[a], distances[b])) }
        }
        for i in 1..<elevations.count {
            if elevations[i] > elevations[high] {
                high = i
            } else if elevations[i] < elevations[high] - 5 {
                if high > low { close() }
                low = i; high = i
            }
            if elevations[i] < elevations[low] { low = i; high = i }
        }
        if high > low { close() }
        return result
    }

    // MARK: Segment matching

    /// Every time the run went along the segment from its start to its end, in order.
    ///
    /// The run has to pass close (30 m, for GPS error) to the segment's points in order; a few
    /// missed points are fine, leaving the line for more than 150 m is not.
    public func efforts(on segment: Segment, radius: Double = 30) -> [Effort] {
        let line = segment.points
        guard line.count > 1, points.count > 1, let first = line.first else { return [] }
        if let segmentBounds = segment.bounds, let bounds, !bounds.expanded(by: radius).intersects(segmentBounds) { return [] }
        let last = line.count - 1
        let allowedMisses = max(2, last / 6)
        var results: [Effort] = []
        var i = 0
        while i < points.count {
            // The closest pass by the start.
            guard points[i].distance(to: first) < radius else { i += 1; continue }
            var start = i
            while start + 1 < points.count, points[start + 1].distance(to: first) < points[start].distance(to: first) { start += 1 }

            var next = 1, misses = 0, lastHit = start, end: Int?
            var k = start + 1
            while k < points.count {
                let travelled = distances[k] - distances[start]
                if travelled > segment.distanceMeters * 1.5 + 200 || distances[k] - distances[lastHit] > 150 { break }
                // The furthest of the next few segment points the run is near.
                var reached: Int?
                for target in next...min(next + 3, last) where points[k].distance(to: line[target]) < radius { reached = target }
                if let reached {
                    misses += reached - next
                    next = reached + 1
                    lastHit = k
                    if next > last {
                        var best = k
                        while best + 1 < points.count, points[best + 1].distance(to: line[last]) < points[best].distance(to: line[last]) { best += 1 }
                        end = best
                        break
                    }
                }
                k += 1
            }
            if let end, misses <= allowedMisses, let effort = effort(from: distances[start], to: distances[end]) {
                // A run that wandered far longer than the segment did not really follow it.
                if effort.meters < segment.distanceMeters * 1.3 + 50 {
                    results.append(Effort(startMeters: effort.startMeters, meters: segment.distanceMeters, seconds: effort.seconds, flatSeconds: effort.flatSeconds * segment.distanceMeters / max(1, effort.meters)))
                    i = end + 1
                    continue
                }
            }
            // Try the next pass by the start, after leaving it.
            i = start + 1
            while i < points.count, points[i].distance(to: first) < radius { i += 1 }
        }
        return results
    }
}
