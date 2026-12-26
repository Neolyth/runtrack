import Foundation

/// Bends a route the runner likes through places they add, and keeps the rest of it.
///
/// Only a stretch near the new places is replaced: the runner leaves the route, passes them, and
/// joins it again further along. Several stretches are tried with real directions, and the result
/// that keeps the length and the climb best, without running back the same way, wins.
public enum RouteBend {
    /// Directions along real paths through these points, first to last.
    public typealias Directions = @Sendable ([GeoPoint]) async throws -> Route

    /// A route within this many meters of a place passes it: a tap on a map is not exact.
    public static let passes = 60.0

    /// - Parameters:
    ///   - stops: the places to pass, in any order. They are visited where they fit the route best.
    ///   - keeping: places added earlier, which the route passes and must go on passing.
    public static func bend(_ route: Route, through stops: [GeoPoint], keeping: [GeoPoint] = [], tries: Int = 4,
                            directions: @escaping Directions) async throws -> Route {
        var result = route
        var kept = keeping
        for group in groups(of: stops, along: route) {
            // Places the route passes already need no change.
            let missing = group.filter { nearest(to: $0, on: result).distance > passes }
            if !missing.isEmpty {
                result = try await bend(result, throughGroup: missing, keeping: kept + group.filter { !missing.contains($0) },
                                        target: route, tries: tries, directions: directions)
            }
            kept += group
        }
        guard result != route else { return route }
        // A different route from here on, so nothing saved for the old one is mistaken for it.
        result.id = UUID()
        result.createdAt = Date()
        result.name = RouteRanking.name(for: result)
        return result
    }

    private static func bend(_ route: Route, throughGroup stops: [GeoPoint], keeping: [GeoPoint], target: Route, tries: Int,
                             directions: @escaping Directions) async throws -> Route {
        let detours = plans(for: route, through: stops, keeping: keeping, target: target.distanceMeters, count: tries)
        var tried: [Result<Route, Error>] = []
        await withTaskGroup(of: Result<Route, Error>.self) { group in
            for detour in detours {
                group.addTask {
                    do {
                        let way = try await directions([route.interpolated(at: detour.leave).geoPoint] + detour.stops + [route.interpolated(at: detour.rejoin).geoPoint])
                        let pieces = [route.piece(from: 0, to: detour.leave), way.piece(from: 0, to: way.distanceMeters),
                                      route.piece(from: detour.rejoin, to: route.distanceMeters)]
                        return .success(Route.spliced(pieces, like: route, isLoop: route.isLoop).withoutSpurs(keeping: stops + keeping))
                    } catch { return .failure(error) }
                }
            }
            for await result in group { tried.append(result) }
        }
        var best: (route: Route, cost: Double)?
        var failure: Error?
        for result in tried {
            switch result {
            case let .success(candidate):
                let cost = cost(of: candidate, stops: stops + keeping, target: target)
                if best.map({ cost < $0.cost }) ?? true { best = (candidate, cost) }
            case let .failure(error): failure = error
            }
        }
        if let best { return best.route }
        throw failure ?? OpenRouteService.Failure.badResponse(L10n.tr("No route found"))
    }

    /// How far a bent route is from what the runner wants, in meters.
    static func cost(of route: Route, stops: [GeoPoint], target: Route) -> Double {
        let length = abs(route.distanceMeters - target.distanceMeters)
        let climb = route.hasElevation && target.hasElevation ? max(0, target.ascentMeters - route.ascentMeters) * climbWeight : 0
        let missed = Double(stops.filter { nearest(to: $0, on: route).distance > passes * 2 }.count) * 2000
        return length + climb + 2 * retracedMeters(route) + missed
    }

    /// Losing a meter of climb weighs like being this many meters too long or short.
    private static let climbWeight = 8.0

    // MARK: Where to leave and rejoin

    struct Detour: Equatable {
        /// Meters along the route.
        var leave: Double
        var rejoin: Double
        /// In the order they are passed.
        var stops: [GeoPoint]
    }

    /// Places next to each other along the route are passed in one go.
    static func groups(of stops: [GeoPoint], along route: Route) -> [[GeoPoint]] {
        let placed = stops.map { (stop: $0, near: nearest(to: $0, on: route)) }.sorted { $0.near.along < $1.near.along }
        var groups: [[GeoPoint]] = []
        var last: (along: Double, distance: Double)?
        for (stop, near) in placed {
            if let last, near.along - last.along < 500 + near.distance + last.distance {
                groups[groups.count - 1].append(stop)
            } else {
                groups.append([stop])
            }
            last = near
        }
        return groups
    }

    /// The most promising stretches to replace, clearly different from each other, best first.
    /// Judged as the crow flies; the real paths are only known once directions are asked for.
    static func plans(for route: Route, through stops: [GeoPoint], keeping: [GeoPoint] = [], target: Double, count: Int) -> [Detour] {
        let total = route.distanceMeters
        guard total > 0, !stops.isEmpty else { return [] }
        let near = stops.map { nearest(to: $0, on: route) }
        let first = near.map(\.along).min()!, last = near.map(\.along).max()!
        let away = near.map(\.distance).max()!
        // Do not cut out places the route already passes for the runner.
        let fixed = keeping.map { nearest(to: $0, on: route).along }
        let reach = min(total * 0.35, max(500, away * 2.5))
        let low = max(0, first - reach, fixed.filter { $0 <= first }.max() ?? 0)
        let high = min(total, last + reach, fixed.filter { $0 >= last }.min() ?? total)
        let step = max(50, (reach + (last - first)) / 30)
        func marks(_ from: Double, _ to: Double) -> [Double] {
            to > from ? Array(stride(from: from, to: to, by: step)) + [to] : [from]
        }
        let origin = route.points[0].geoPoint
        let project = { (p: GeoPoint) in LocalPlane.project(p, origin: origin) }
        let gap = { (a: LocalPlane.XY, b: LocalPlane.XY) in hypot(a.x - b.x, a.y - b.y) }
        let orders = permutations(stops).map { order in (stops: order, xy: order.map(project)) }
        let center = LocalPlane.XY(x: orders[0].xy.map(\.x).reduce(0, +) / Double(stops.count), y: orders[0].xy.map(\.y).reduce(0, +) / Double(stops.count))
        let rejoins = marks(last, high).map { (along: $0, xy: project(route.interpolated(at: $0).geoPoint)) }

        var found: [(detour: Detour, cost: Double)] = []
        for leave in marks(low, first) {
            let a = project(route.interpolated(at: leave).geoPoint)
            for (rejoin, b) in rejoins where rejoin > leave {
                var way: (stops: [GeoPoint], meters: Double)?
                for order in orders {
                    var meters = gap(a, order.xy[0]) + gap(order.xy[order.xy.count - 1], b)
                    for (p, q) in zip(order.xy, order.xy.dropFirst()) { meters += gap(p, q) }
                    if way.map({ meters < $0.meters }) ?? true { way = (order.stops, meters) }
                }
                guard let way else { continue }
                let length = total - (rejoin - leave) + way.meters * LoopShape.detourFactor
                // Leaving and coming back in the same direction means running the same way twice.
                let out = gap(center, a), back = gap(center, b)
                let angle = out > 1 && back > 1
                    ? abs(Angle.difference(from: atan2(a.x - center.x, a.y - center.y) * 180 / .pi, to: atan2(b.x - center.x, b.y - center.y) * 180 / .pi)) : 0
                let retraced = max(0, 1 - angle / 60) * min(out, back) * 2
                let lost = climb(of: route, from: leave, to: rejoin) * climbWeight
                found.append((Detour(leave: leave, rejoin: rejoin, stops: way.stops),
                              abs(length - target) + 2 * retraced + 0.5 * (rejoin - leave) + lost))
            }
        }
        found.sort { $0.cost < $1.cost }
        var chosen: [Detour] = []
        for apart in [max(200, away * 0.5), 100, 0] {
            for (detour, _) in found where chosen.count < count && !chosen.contains(detour) {
                if chosen.allSatisfy({ abs($0.leave - detour.leave) + abs($0.rejoin - detour.rejoin) >= apart }) { chosen.append(detour) }
            }
        }
        return chosen
    }

    private static func climb(of route: Route, from low: Double, to high: Double) -> Double {
        guard route.hasElevation, high > low else { return 0 }
        var up = 0.0
        var last = route.interpolated(at: low).elevation ?? 0
        for at in stride(from: low + 100, through: high, by: 100) {
            let now = route.interpolated(at: at).elevation ?? last
            up += max(0, now - last)
            last = now
        }
        return up
    }

    private static func permutations(_ stops: [GeoPoint]) -> [[GeoPoint]] {
        // The app allows a handful of places; beyond that the given order has to do.
        guard stops.count > 1, stops.count <= 5 else { return [stops] }
        return stops.indices.flatMap { i -> [[GeoPoint]] in
            var rest = stops
            let first = rest.remove(at: i)
            return permutations(rest).map { [first] + $0 }
        }
    }

    // MARK: Measuring

    /// How far a place is from the route, and where along it the closest point is.
    static func nearest(to p: GeoPoint, on route: Route) -> (along: Double, distance: Double) {
        guard route.points.count > 1 else { return (0, .infinity) }
        let origin = route.points[0].geoPoint
        let here = LocalPlane.project(p, origin: origin)
        let d = route.cumulativeDistances
        var best = (along: 0.0, distance: Double.infinity)
        var a = LocalPlane.project(origin, origin: origin)
        for i in 1..<route.points.count {
            let b = LocalPlane.project(route.points[i].geoPoint, origin: origin)
            let (distance, t) = LocalPlane.distance(from: here, toSegment: a, b)
            if distance < best.distance { best = (d[i - 1] + (d[i] - d[i - 1]) * t, distance) }
            a = b
        }
        return best
    }

    /// Meters of the route that are run a second time in the other direction.
    static func retracedMeters(_ route: Route) -> Double {
        let step = 25.0
        let n = Int(route.distanceMeters / step)
        guard n > 4, let origin = route.start else { return 0 }
        let xy = (0...n).map { LocalPlane.project(route.interpolated(at: Double($0) * step).geoPoint, origin: origin) }
        var count = 0
        for j in 1..<n {
            let v = LocalPlane.XY(x: xy[j + 1].x - xy[j].x, y: xy[j + 1].y - xy[j].y)
            let again = (0..<j).contains { i in
                guard LocalPlane.distance(from: xy[j], toSegment: xy[i], xy[i + 1]).distance <= 15 else { return false }
                let w = LocalPlane.XY(x: xy[i + 1].x - xy[i].x, y: xy[i + 1].y - xy[i].y)
                let lengths = hypot(v.x, v.y) * hypot(w.x, w.y)
                return lengths > 0 && (v.x * w.x + v.y * w.y) / lengths < -0.7
            }
            if again { count += 1 }
        }
        return Double(count) * step
    }
}
