import Foundation

/// Works out turns from the shape of a route, for routes that come without directions
/// (or with directions that only name the street, like Apple Maps).
public enum TurnDetector {
    /// Change of direction at a point of the route, in degrees, positive to the right.
    /// Compares the heading over `span` meters before the point with the `span` meters after it,
    /// so small wiggles of the path do not count.
    public static func headingChange(in route: Route, at index: Int, span: Double = 20) -> Double? {
        let d = route.cumulativeDistances
        guard index > 0, index < route.points.count - 1 else { return nil }
        let here = route.points[index].geoPoint
        guard let before = point(in: route, atDistance: d[index] - span),
              let after = point(in: route, atDistance: d[index] + span) else { return nil }
        guard before.distance(to: here) > 3, here.distance(to: after) > 3 else { return nil }
        return Angle.difference(from: before.bearing(to: here), to: here.bearing(to: after))
    }

    /// The turn at a point, or nil when the path carries on roughly straight.
    public static func turn(in route: Route, at index: Int) -> TurnKind? {
        headingChange(in: route, at: index).flatMap(TurnKind.forHeadingChange)
    }

    /// Finds the clear turns of a route: sharp changes of direction at least `minimumGap`
    /// meters apart. Gentle curves spread over a long stretch are not turns.
    /// With `keepsSwaps` a right right after a left stays a turn of its own.
    public static func detectTurns(in route: Route, minimumGap: Double = 30, keepsSwaps: Bool = false) -> [RouteManeuver] {
        let d = route.cumulativeDistances
        guard route.points.count > 2 else { return [] }
        var candidates: [(index: Int, change: Double)] = []
        for i in 1..<(route.points.count - 1) {
            // Look only at points where the path actually bends a little.
            guard let change = headingChange(in: route, at: i), abs(change) >= 35 else { continue }
            candidates.append((i, change))
        }
        // Within each bend keep the point where it turns most.
        var result: [RouteManeuver] = []
        var lastDistance = -Double.infinity
        var group: [(index: Int, change: Double)] = []
        func flush() {
            guard let best = group.max(by: { abs($0.change) < abs($1.change) }),
                  let kind = TurnKind.forHeadingChange(best.change) else { group = []; return }
            if d[best.index] - lastDistance >= minimumGap {
                result.append(RouteManeuver(kind: kind, pointIndex: best.index))
                lastDistance = d[best.index]
            }
            group = []
        }
        for candidate in candidates {
            if let last = group.last, d[candidate.index] - d[last.index] > 15 || (keepsSwaps && last.change * candidate.change < 0) { flush() }
            group.append(candidate)
        }
        flush()
        return result
    }

    /// The point `meters` from the start, interpolated. Nil outside the route.
    static func point(in route: Route, atDistance meters: Double) -> GeoPoint? {
        let d = route.cumulativeDistances
        guard meters >= 0, let total = d.last, meters <= total else { return nil }
        var low = 0, high = d.count - 1
        while high - low > 1 {
            let mid = (low + high) / 2
            if d[mid] <= meters { low = mid } else { high = mid }
        }
        let span = d[high] - d[low]
        let f = span > 0 ? (meters - d[low]) / span : 0
        let a = route.points[low], b = route.points[high]
        return GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f)
    }
}

public extension Route {
    /// The route with its turns worked out from its shape, plus start and finish.
    func withDetectedTurns() -> Route {
        var all = [RouteManeuver(kind: .depart, pointIndex: 0)] + TurnDetector.detectTurns(in: self)
        all.append(RouteManeuver(kind: .arrive, pointIndex: max(0, points.count - 1)))
        return Route(id: id, name: name, createdAt: createdAt, points: points, maneuvers: all, isLoop: isLoop, source: source)
    }

    /// Fills in or corrects the kind of each maneuver from the route's shape, and drops
    /// the ones where the path just carries on (for example where only the street name changes).
    func withClassifiedTurns() -> Route {
        var result: [RouteManeuver] = []
        for m in maneuvers {
            if !m.kind.isTurn || m.kind == .roundabout || m.kind == .keepLeft || m.kind == .keepRight {
                result.append(m)
            } else if let kind = TurnDetector.turn(in: self, at: m.pointIndex) {
                var m = m
                m.kind = kind
                result.append(m)
            }
        }
        return Route(id: id, name: name, createdAt: createdAt, points: points, maneuvers: result, isLoop: isLoop, source: source)
    }
}
