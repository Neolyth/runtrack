import Foundation

/// A place on Earth, in degrees.
public struct GeoPoint: Codable, Equatable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in meters.
    public func distance(to other: GeoPoint) -> Double {
        let earthRadius = 6_371_000.0
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLat = lat2 - lat1
        let dLon = (other.longitude - longitude) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2) + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return earthRadius * 2 * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Compass direction towards another point, 0 = north, 90 = east.
    public func bearing(to other: GeoPoint) -> Double {
        let lat1 = latitude * .pi / 180, lat2 = other.latitude * .pi / 180
        let dLon = (other.longitude - longitude) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return Angle.normalized(atan2(y, x) * 180 / .pi)
    }

    /// The point reached by going `meters` in compass direction `bearing`.
    public func moved(meters: Double, bearing: Double) -> GeoPoint {
        let radians = bearing * .pi / 180
        let north = meters * cos(radians), east = meters * sin(radians)
        return GeoPoint(
            latitude: latitude + north / 111_195,
            longitude: longitude + east / (111_195 * max(0.01, cos(latitude * .pi / 180)))
        )
    }
}

public extension TrackPoint {
    var geoPoint: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}

enum Angle {
    /// 0 ..< 360.
    static func normalized(_ degrees: Double) -> Double {
        let value = degrees.truncatingRemainder(dividingBy: 360)
        return value < 0 ? value + 360 : value
    }

    /// -180 ... 180, positive is clockwise (to the right).
    static func difference(from a: Double, to b: Double) -> Double {
        var d = (b - a).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        return d
    }
}

/// One point of a planned route.
public struct RoutePoint: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    /// Meters above sea level, when known.
    public var elevation: Double?

    public init(latitude: Double, longitude: Double, elevation: Double? = nil) {
        self.latitude = latitude
        self.longitude = longitude
        self.elevation = elevation
    }

    public var geoPoint: GeoPoint { GeoPoint(latitude: latitude, longitude: longitude) }
}

/// What the runner has to do at a point of the route.
public enum TurnKind: String, Codable, Sendable, CaseIterable {
    case depart, left, right, sharpLeft, sharpRight, slightLeft, slightRight, keepLeft, keepRight, straight, uTurn, roundabout, arrive

    /// SF Symbol for the direction arrow.
    public var symbolName: String {
        switch self {
        case .depart: return "figure.run"
        case .left: return "arrow.turn.up.left"
        case .right: return "arrow.turn.up.right"
        case .sharpLeft: return "arrow.turn.left.down"
        case .sharpRight: return "arrow.turn.right.down"
        case .slightLeft, .keepLeft: return "arrow.up.left"
        case .slightRight, .keepRight: return "arrow.up.right"
        case .straight: return "arrow.up"
        case .uTurn: return "arrow.uturn.down"
        case .roundabout: return "arrow.triangle.turn.up.right.circle"
        case .arrive: return "flag.checkered"
        }
    }

    /// "Turn left", as shown on screen, in the app's language.
    public var title: String {
        switch self {
        case .depart: return L10n.tr("Start")
        case .left: return L10n.tr("Turn left")
        case .right: return L10n.tr("Turn right")
        case .sharpLeft: return L10n.tr("Sharp left")
        case .sharpRight: return L10n.tr("Sharp right")
        case .slightLeft: return L10n.tr("Bear left")
        case .slightRight: return L10n.tr("Bear right")
        case .keepLeft: return L10n.tr("Keep left")
        case .keepRight: return L10n.tr("Keep right")
        case .straight: return L10n.tr("Straight on")
        case .uTurn: return L10n.tr("Turn around")
        case .roundabout: return L10n.tr("Roundabout")
        case .arrive: return L10n.tr("Finish")
        }
    }

    /// "Turn left" in English, for the English spoken directions.
    var englishTitle: String {
        switch self {
        case .depart: return "Start"
        case .left: return "Turn left"
        case .right: return "Turn right"
        case .sharpLeft: return "Sharp left"
        case .sharpRight: return "Sharp right"
        case .slightLeft: return "Bear left"
        case .slightRight: return "Bear right"
        case .keepLeft: return "Keep left"
        case .keepRight: return "Keep right"
        case .straight: return "Straight on"
        case .uTurn: return "Turn around"
        case .roundabout: return "Roundabout"
        case .arrive: return "Finish"
        }
    }

    /// Whether the runner is told about it. Departure and arrival have their own cues.
    public var isTurn: Bool { self != .depart && self != .arrive }

    /// The kind of turn for a change of direction in degrees (positive is to the right),
    /// or nil when it is too small to mention.
    public static func forHeadingChange(_ degrees: Double) -> TurnKind? {
        let size = abs(degrees)
        let right = degrees > 0
        switch size {
        case ..<35: return nil
        case ..<60: return right ? .slightRight : .slightLeft
        case ..<125: return right ? .right : .left
        case ..<165: return right ? .sharpRight : .sharpLeft
        default: return .uTurn
        }
    }
}

/// A turn or other instruction along a route.
public struct RouteManeuver: Codable, Equatable, Sendable {
    public var kind: TurnKind
    /// Index into the route's points where it happens.
    public var pointIndex: Int
    /// Street or path name, if it has one.
    public var street: String?
    /// For roundabouts: which exit to take.
    public var exitNumber: Int?
    /// True where another way leads on in much the same direction, so the runner must pick a side.
    public var atFork: Bool?
    /// What the turn leads onto, when that differs from the way before it.
    public var way: WayKind?

    public init(kind: TurnKind, pointIndex: Int, street: String? = nil, exitNumber: Int? = nil) {
        self.kind = kind
        self.pointIndex = pointIndex
        let trimmed = street?.trimmingCharacters(in: .whitespaces) ?? ""
        self.street = (trimmed.isEmpty || trimmed == "-") ? nil : trimmed
        self.exitNumber = exitNumber
    }
}

/// A path to run, planned ahead.
public struct Route: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public private(set) var points: [RoutePoint]
    /// Sorted by position along the route.
    public private(set) var maneuvers: [RouteManeuver]
    /// Ends where it starts.
    public var isLoop: Bool
    /// Where the route came from, for example "Apple Maps".
    public var source: String
    /// How much of it is on roads, in woods and through fields, when known.
    public var ground: GroundMix?

    /// Distance from the start to each point, in meters.
    public private(set) var cumulativeDistances: [Double] = []
    public private(set) var ascentMeters: Double = 0
    public private(set) var descentMeters: Double = 0

    private enum CodingKeys: String, CodingKey { case id, name, createdAt, points, maneuvers, isLoop, source, ground }

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date(), points: [RoutePoint], maneuvers: [RouteManeuver] = [], isLoop: Bool, source: String) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.points = points
        self.maneuvers = maneuvers
        self.isLoop = isLoop
        self.source = source
        recompute()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        points = try c.decode([RoutePoint].self, forKey: .points)
        maneuvers = try c.decode([RouteManeuver].self, forKey: .maneuvers)
        isLoop = try c.decode(Bool.self, forKey: .isLoop)
        source = try c.decode(String.self, forKey: .source)
        ground = try c.decodeIfPresent(GroundMix.self, forKey: .ground)
        recompute()
    }

    /// The same route with other maneuvers.
    func replacingManeuvers(_ new: [RouteManeuver]) -> Route {
        var copy = self
        copy.maneuvers = new.sorted { $0.pointIndex < $1.pointIndex }
        return copy
    }

    public var distanceMeters: Double { cumulativeDistances.last ?? 0 }
    public var start: GeoPoint? { points.first?.geoPoint }
    public var hasElevation: Bool { points.contains { $0.elevation != nil } }
    /// Climb per kilometer, the measure of how hilly a route is.
    public var climbPerKilometer: Double { distanceMeters > 0 ? ascentMeters / (distanceMeters / 1000) : 0 }

    /// Meters from the start of the route at which a maneuver happens.
    public func distance(of maneuver: RouteManeuver) -> Double {
        cumulativeDistances[min(max(0, maneuver.pointIndex), cumulativeDistances.count - 1)]
    }

    /// The turns the runner is told about, without departure and arrival.
    public var turns: [RouteManeuver] { maneuvers.filter { $0.kind.isTurn } }

    /// Elevation along the route at about `samples` evenly spaced distances.
    public func elevationProfile(samples: Int = 80) -> [(distance: Double, elevation: Double)] {
        guard hasElevation, points.count > 1, samples > 1 else { return [] }
        var result: [(Double, Double)] = []
        var index = 0
        for step in 0..<samples {
            let target = distanceMeters * Double(step) / Double(samples - 1)
            while index < points.count - 1, cumulativeDistances[index + 1] < target { index += 1 }
            let next = min(index + 1, points.count - 1)
            guard let e0 = points[index].elevation ?? points[next].elevation, let e1 = points[next].elevation ?? points[index].elevation else { continue }
            let span = cumulativeDistances[next] - cumulativeDistances[index]
            let fraction = span > 0 ? (target - cumulativeDistances[index]) / span : 0
            result.append((target, e0 + (e1 - e0) * min(1, max(0, fraction))))
        }
        return result
    }

    /// Indices of about `count` points spread evenly by distance, always including the first and last.
    public func evenlySpacedIndices(count: Int) -> [Int] {
        guard points.count > count, count > 1 else { return Array(points.indices) }
        var result: [Int] = []
        var index = 0
        for step in 0..<count {
            let target = distanceMeters * Double(step) / Double(count - 1)
            while index < points.count - 1, cumulativeDistances[index] < target { index += 1 }
            if result.last != index { result.append(index) }
        }
        if result.last != points.count - 1 { result.append(points.count - 1) }
        return result
    }

    /// Sets elevations measured at some points and fills in the others by distance.
    public func withElevations(_ elevations: [Double], at indices: [Int]) -> Route {
        let known = zip(indices, elevations).filter { $0.0 >= 0 && $0.0 < points.count }.sorted { $0.0 < $1.0 }
        guard !known.isEmpty else { return self }
        var copy = self
        var k = 0
        for i in points.indices {
            while k < known.count - 1, known[k + 1].0 <= i { k += 1 }
            let (i0, e0) = known[k]
            if i <= i0 || k == known.count - 1 {
                copy.points[i].elevation = i <= i0 ? e0 : known[k].1
                continue
            }
            let (i1, e1) = known[k + 1]
            let span = cumulativeDistances[i1] - cumulativeDistances[i0]
            let fraction = span > 0 ? (cumulativeDistances[i] - cumulativeDistances[i0]) / span : 0
            copy.points[i].elevation = e0 + (e1 - e0) * fraction
        }
        copy.recompute()
        return copy
    }

    /// The same route with fewer points: drops points closer than `tolerance` meters to the
    /// line through their neighbors. Points where a maneuver happens are kept.
    public func simplified(tolerance: Double = 4) -> Route {
        guard points.count > 2 else { return self }
        let origin = points[0].geoPoint
        let xy = points.map { LocalPlane.project($0.geoPoint, origin: origin) }
        var keep = [Bool](repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        for m in maneuvers where m.pointIndex >= 0 && m.pointIndex < points.count { keep[m.pointIndex] = true }

        // Douglas-Peucker between each pair of points that must be kept.
        let anchors = keep.indices.filter { keep[$0] }
        var stack: [(Int, Int)] = zip(anchors, anchors.dropFirst()).map { ($0, $1) }
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            var farthest = a, farthestDistance = 0.0
            for i in (a + 1)..<b {
                let d = LocalPlane.distance(from: xy[i], toSegment: xy[a], xy[b]).distance
                if d > farthestDistance { farthest = i; farthestDistance = d }
            }
            if farthestDistance > tolerance {
                keep[farthest] = true
                stack.append((a, farthest))
                stack.append((farthest, b))
            }
        }

        var newIndex = [Int](repeating: 0, count: points.count)
        var kept: [RoutePoint] = []
        for i in points.indices {
            if keep[i] { kept.append(points[i]) }
            newIndex[i] = max(0, kept.count - 1)
        }
        // Keep the climb figures of the detailed route.
        var copy = self
        let ascent = ascentMeters, descent = descentMeters
        copy.points = kept
        copy.maneuvers = maneuvers.map { m in
            var m = m
            m.pointIndex = newIndex[min(max(0, m.pointIndex), points.count - 1)]
            return m
        }
        copy.recompute()
        copy.ascentMeters = ascent
        copy.descentMeters = descent
        return copy
    }

    private mutating func recompute() {
        var total = 0.0
        var distances: [Double] = []
        distances.reserveCapacity(points.count)
        for i in points.indices {
            if i > 0 { total += points[i - 1].geoPoint.distance(to: points[i].geoPoint) }
            distances.append(total)
        }
        cumulativeDistances = distances
        maneuvers.sort { $0.pointIndex < $1.pointIndex }

        // Climb, ignoring wobbles smaller than a few meters.
        var ascent = 0.0, descent = 0.0
        var reference: Double?
        for point in points {
            guard let e = point.elevation else { continue }
            guard let r = reference else { reference = e; continue }
            if e - r >= 3 { ascent += e - r; reference = e } else if r - e >= 3 { descent += r - e; reference = e }
        }
        ascentMeters = ascent
        descentMeters = descent
    }
}

/// Flat x/y meters around an origin, accurate enough within a few tens of kilometers.
enum LocalPlane {
    struct XY: Equatable { var x: Double; var y: Double }

    static func project(_ p: GeoPoint, origin: GeoPoint) -> XY {
        XY(x: (p.longitude - origin.longitude) * 111_195 * cos(origin.latitude * .pi / 180),
           y: (p.latitude - origin.latitude) * 111_195)
    }

    /// Distance from a point to a segment, and how far along the segment (0...1) the closest point is.
    static func distance(from p: XY, toSegment a: XY, _ b: XY) -> (distance: Double, fraction: Double) {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        var t = 0.0
        if lengthSquared > 0 { t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared)) }
        let cx = a.x + t * dx, cy = a.y + t * dy
        return (((p.x - cx) * (p.x - cx) + (p.y - cy) * (p.y - cy)).squareRoot(), t)
    }
}
