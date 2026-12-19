import Foundation

/// Cutting routes into pieces and putting them back together, for guidance that starts where
/// the runner is and for new ways back to the route.
public extension Route {
    /// A stretch of the route, from `low` to `high` meters, with the turns inside it.
    struct Piece: Sendable {
        public var points: [RoutePoint]
        /// Indices into `points`.
        public var maneuvers: [RouteManeuver]
        /// True for a way the route did not have (along paths or straight): its turns are worked out from its shape.
        public var isNew: Bool

        public init(points: [RoutePoint], maneuvers: [RouteManeuver] = [], isNew: Bool) {
            self.points = points
            self.maneuvers = maneuvers
            self.isNew = isNew
        }

        public init(_ points: [GeoPoint]) {
            self.init(points: points.map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }, isNew: true)
        }
    }

    func piece(from low: Double, to high: Double) -> Piece {
        let low = max(0, low), high = min(distanceMeters, high)
        let d = cumulativeDistances
        guard points.count > 1, high > low else { return Piece(points: [], isNew: false) }
        var result: [RoutePoint] = [interpolated(at: low)]
        var indexMap: [Int: Int] = [:]
        for i in points.indices where d[i] > low + 0.5 && d[i] < high - 0.5 {
            indexMap[i] = result.count
            result.append(points[i])
        }
        result.append(interpolated(at: high))
        let kept = maneuvers.compactMap { m -> RouteManeuver? in
            guard m.kind.isTurn, let index = indexMap[m.pointIndex] else { return nil }
            var m = m
            m.pointIndex = index
            return m
        }
        return Piece(points: result, maneuvers: kept, isNew: false)
    }

    /// The point `meters` from the start, with its height.
    func interpolated(at meters: Double) -> RoutePoint {
        let d = cumulativeDistances
        guard let total = d.last, points.count > 1 else { return points.first ?? RoutePoint(latitude: 0, longitude: 0) }
        let m = max(0, min(total, meters))
        var low = 0, high = d.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if d[mid] <= m { low = mid } else { high = mid }
        }
        let span = d[high] - d[low]
        let f = span > 0 ? (m - d[low]) / span : 0
        let a = points[low], b = points[high]
        let e: Double? = a.elevation.flatMap { ea in b.elevation.map { ea + ($0 - ea) * f } } ?? a.elevation ?? b.elevation
        return RoutePoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f, elevation: e)
    }

    /// Puts pieces together into one route. Turns of new pieces, and turns where two pieces
    /// meet, are worked out from the shape; the others are kept with their street names.
    static func spliced(_ pieces: [Piece], like original: Route, isLoop: Bool) -> Route {
        var all: [RoutePoint] = []
        var kept: [RouteManeuver] = []
        var newRanges: [ClosedRange<Int>] = []
        var seams: [Int] = []
        for piece in pieces where !piece.points.isEmpty {
            var points = piece.points
            var shift = all.count
            if let last = all.last, let first = points.first,
               last.geoPoint.distance(to: first.geoPoint) < 1 {
                points.removeFirst()
                shift -= 1
            }
            if !all.isEmpty { seams.append(max(0, all.count - 1)) }
            let start = all.count
            all += points
            if piece.isNew, all.count > start { newRanges.append(max(0, start - 1)...(all.count - 1)) }
            kept += piece.maneuvers.map { m in
                var m = m
                m.pointIndex = max(0, m.pointIndex + shift)
                return m
            }
        }
        var route = Route(id: original.id, name: original.name, createdAt: original.createdAt, points: all,
                          maneuvers: [], isLoop: isLoop, source: original.source)
        guard all.count > 1 else { return route }
        let d = route.cumulativeDistances
        func nearSeam(_ index: Int) -> Bool { seams.contains { abs(d[$0] - d[min(index, d.count - 1)]) <= 30 } }
        func inNew(_ index: Int) -> Bool { newRanges.contains { $0.contains(index) } }
        var maneuvers = kept.filter { !nearSeam($0.pointIndex) && !inNew($0.pointIndex) }
        for turn in TurnDetector.detectTurns(in: route) where nearSeam(turn.pointIndex) || inNew(turn.pointIndex) {
            maneuvers.append(turn)
        }
        maneuvers.append(RouteManeuver(kind: .depart, pointIndex: 0))
        maneuvers.append(RouteManeuver(kind: .arrive, pointIndex: all.count - 1))
        route = Route(id: original.id, name: original.name, createdAt: original.createdAt, points: all,
                      maneuvers: maneuvers, isLoop: isLoop, source: original.source)
        return route
    }

    /// A loop started at `along` meters: from there round to the finish and on from its start back to there.
    func rotated(toStartAt along: Double) -> Route {
        guard isLoop, along > 10, along < distanceMeters - 10 else { return self }
        return Route.spliced([piece(from: along, to: distanceMeters), piece(from: 0, to: along)], like: self, isLoop: true)
    }

    /// The same sharp turns the shape shows, added where the route has none nearby.
    ///
    /// Apple Maps only gives a direction where the street or path name changes, so a sharp turn
    /// from one unnamed forest path onto another can come without one.
    func withMissingTurnsAdded() -> Route {
        guard points.count > 2 else { return self }
        let existing = maneuvers.map { distance(of: $0) }
        var added = maneuvers
        for turn in TurnDetector.detectTurns(in: self) {
            guard let kind = Optional(turn.kind), kind != .slightLeft, kind != .slightRight else { continue }
            let at = distance(of: turn)
            if existing.contains(where: { abs($0 - at) <= 25 }) { continue }
            added.append(turn)
        }
        guard added.count != maneuvers.count else { return self }
        return Route(id: id, name: name, createdAt: createdAt, points: points, maneuvers: added, isLoop: isLoop, source: source)
    }
}
