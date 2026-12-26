import Foundation

/// Out-and-back detours ("spurs"): stretches where a route runs out along a way and then comes
/// straight back along the same way. Routing services make them when a point they were asked to
/// pass lies at the end of a dead end, or off any path. Nobody wants to run them.
public enum Spurs {
    /// The spurs of a route, as (where it leaves, where it is back) point indices.
    ///
    /// - Parameters:
    ///   - junction: the path must come back within this many meters of where it left.
    ///   - corridor: the way back must stay this close to the way out, and the other way round.
    ///   - minimumMeters: shorter detours (there and back together) are left alone.
    ///   - maximumMeters: longer ones are not looked for, to keep the search quick.
    public static func find(in route: Route, junction: Double = 20, corridor: Double = 18,
                            minimumMeters: Double = 30, maximumMeters: Double = 3000) -> [(from: Int, to: Int)] {
        let n = route.points.count
        guard n > 3 else { return [] }
        let d = route.cumulativeDistances
        let origin = route.points[0].geoPoint
        let xy = route.points.map { LocalPlane.project($0.geoPoint, origin: origin) }
        func gap(_ a: Int, _ b: Int) -> Double { hypot(xy[a].x - xy[b].x, xy[a].y - xy[b].y) }

        var result: [(Int, Int)] = []
        var i = 0
        while i < n - 2 {
            var found: Int?
            var j = i + 2
            while j < n, d[j] - d[i] <= maximumMeters {
                if d[j] - d[i] >= minimumMeters, gap(i, j) <= junction,
                   // Never the whole route: a route that is all out and back has nothing better.
                   !(i == 0 && j == n - 1),
                   carriesOn(route, from: i, to: j),
                   retraces(xy, from: i, to: j, corridor: corridor) {
                    found = j
                }
                j += 1
            }
            if let found, d[found] - d[i] < route.distanceMeters * 0.5 {
                result.append((i, found))
                i = found
            } else {
                i += 1
            }
        }
        return result
    }

    /// Whether the route, with the detour cut out, would carry on rather than turn back where it
    /// came from. A route that is itself just out and back has to keep its turnaround.
    static func carriesOn(_ route: Route, from a: Int, to b: Int) -> Bool {
        let d = route.cumulativeDistances
        guard a > 0, b < route.points.count - 1,
              let before = TurnDetector.point(in: route, atDistance: max(0, d[a] - 20)),
              let after = TurnDetector.point(in: route, atDistance: min(route.distanceMeters, d[b] + 20)) else { return true }
        let here = route.points[a].geoPoint, back = route.points[b].geoPoint
        guard before.distance(to: here) > 3, back.distance(to: after) > 3 else { return true }
        return abs(Angle.difference(from: before.bearing(to: here), to: back.bearing(to: after))) < 150
    }

    /// Whether the path from `a` to `b` goes out to some point and back the same way.
    static func retraces(_ xy: [LocalPlane.XY], from a: Int, to b: Int, corridor: Double) -> Bool {
        // The turning point is the one farthest from where the detour leaves.
        var tip = a, farthest = 0.0
        for k in a...b {
            let distance = hypot(xy[k].x - xy[a].x, xy[k].y - xy[a].y)
            if distance > farthest { farthest = distance; tip = k }
        }
        guard tip > a, tip < b, farthest > 10 else { return false }
        return covered(xy, points: tip...b, byPath: a...tip, corridor: corridor)
            && covered(xy, points: a...tip, byPath: tip...b, corridor: corridor)
    }

    /// Whether every point in `points` lies within `corridor` of the path through `path`.
    private static func covered(_ xy: [LocalPlane.XY], points: ClosedRange<Int>, byPath path: ClosedRange<Int>, corridor: Double) -> Bool {
        for p in points {
            var near = false
            var s = path.lowerBound
            while s < path.upperBound {
                if LocalPlane.distance(from: xy[p], toSegment: xy[s], xy[s + 1]).distance <= corridor { near = true; break }
                s += 1
            }
            if !near { return false }
        }
        return true
    }
}

public extension Route {
    /// The route without its out-and-back detours. Turns are kept where the path still goes
    /// through them; where a detour was cut out, the turn there is worked out again from the shape.
    ///
    /// A detour that is the only way to one of the places in `keeping` stays.
    func withoutSpurs(keeping places: [GeoPoint] = []) -> Route {
        let spurs = Spurs.find(in: self).filter { spur in
            let low = cumulativeDistances[spur.from], high = cumulativeDistances[spur.to]
            let rest = places.isEmpty ? self : Route(name: "", points: Array(points[...spur.from]) + Array(points[spur.to...]), isLoop: isLoop, source: "")
            return places.allSatisfy { place in
                let near = RouteBend.nearest(to: place, on: self)
                return near.along < low || near.along > high || RouteBend.nearest(to: place, on: rest).distance <= RouteBend.passes
            }
        }
        guard !spurs.isEmpty else { return self }
        var removed = [Bool](repeating: false, count: points.count)
        // Keep the point where the path comes back; drop where it left and everything in between,
        // so the path joins smoothly from before the detour to after it.
        for (from, to) in spurs {
            for k in max(1, from)..<to { removed[k] = true }
        }
        var newIndex = [Int](repeating: -1, count: points.count)
        var kept: [RoutePoint] = []
        for k in points.indices where !removed[k] {
            newIndex[k] = kept.count
            kept.append(points[k])
        }
        var rejoined = Set<Int>()
        for (_, to) in spurs { rejoined.insert(newIndex[to]) }

        var keptManeuvers: [RouteManeuver] = []
        for m in maneuvers {
            let index = min(max(0, m.pointIndex), points.count - 1)
            guard newIndex[index] >= 0 else { continue }
            var m = m
            m.pointIndex = newIndex[index]
            keptManeuvers.append(m)
        }
        var route = Route(id: id, name: name, createdAt: createdAt, points: kept, maneuvers: keptManeuvers, isLoop: isLoop, source: source)

        // Where the detour was, the old instruction (into or out of the dead end) no longer fits.
        var fixed = route.maneuvers.filter { !(rejoined.contains($0.pointIndex) && $0.kind.isTurn) }
        for index in rejoined {
            let old = route.maneuvers.first { $0.pointIndex == index && $0.kind.isTurn }
            if let kind = TurnDetector.turn(in: route, at: index) {
                fixed.append(RouteManeuver(kind: kind, pointIndex: index, street: old?.street))
            }
        }
        route = Route(id: id, name: name, createdAt: createdAt, points: kept, maneuvers: fixed, isLoop: isLoop, source: source)
        return route
    }
}
