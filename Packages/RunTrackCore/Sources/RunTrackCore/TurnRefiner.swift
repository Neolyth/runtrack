import Foundation

/// Makes a route's turns match what the runner sees on the ground.
///
/// Routing services list every change of path, also where a path only swaps to the other side of
/// the street ("right, then left" on a straight road), and a turn worked out from the shape alone
/// says "slight left" for a bend of the road that offers no choice. This goes through the turns
/// and, when the paths around the route are known, looks at the junctions: swaps and mere bends
/// are left out, and where two ways lead on in much the same direction the runner is told which
/// side of the fork to take.
enum TurnRefiner {
    /// A swap of sides happens within this many meters along the route.
    private static let jogLength = 35.0
    /// And moves the route sideways by no more than this, about the width of a street.
    private static let jogWidth = 20.0

    private struct Candidate {
        var maneuver: RouteManeuver
        var at: Double
        /// Change of direction measured close to the turn, positive to the right.
        var change: Double
    }

    static func refine(_ route: Route, network: PathNetwork?) -> Route {
        guard route.points.count > 2 else { return route }
        let map = network.map { JunctionMap(route: route, network: $0) }
        let (kept, jogs) = withoutJogs(candidates(in: route), route: route, network: network)
        let sharp = kept.filter { abs($0.change) >= 35 }.map(\.at)
        var turns = kept.compactMap { turn in
            judge(turn, route: route, map: map, nextTurnClose: sharp.contains { $0 > turn.at && $0 - turn.at <= 30 })
        }
        if let map {
            for (at, fork) in map.openForks(awayFrom: sharp + jogs) {
                let d = route.cumulativeDistances
                guard let index = d.indices.min(by: { abs(d[$0] - at) < abs(d[$1] - at) }), abs(d[index] - at) <= 15,
                      index > 0, index < d.count - 1,
                      !turns.contains(where: { $0.maneuver.pointIndex == index }) else { continue }
                var m = RouteManeuver(kind: fork, pointIndex: index)
                m.atFork = true
                turns.append(Candidate(maneuver: m, at: d[index], change: 0))
            }
            turns = turns.map { turn in
                var turn = turn
                if turn.maneuver.street == nil { turn.maneuver.way = map.newWay(at: turn.at) }
                return turn
            }
        }
        var result = route.maneuvers.filter { !$0.kind.isTurn }
        result += turns.map(\.maneuver)
        return route.replacingManeuvers(result)
    }

    /// The turns the route came with and those its shape shows.
    private static func candidates(in route: Route) -> [Candidate] {
        let d = route.cumulativeDistances
        let given = route.turns.filter { $0.pointIndex > 0 && $0.pointIndex < d.count - 1 }
        var all = given
        for turn in TurnDetector.detectTurns(in: route, minimumGap: 5, keepsSwaps: true)
        where !given.contains(where: { abs(d[$0.pointIndex] - d[turn.pointIndex]) <= 12 }) {
            all.append(turn)
        }
        all.sort { $0.pointIndex < $1.pointIndex }
        return all.enumerated().map { i, m in
            // Measure no farther than the neighboring turns, so they do not blur this one.
            let at = d[m.pointIndex]
            let gap = min(i > 0 ? at - d[all[i - 1].pointIndex] : .infinity,
                          i + 1 < all.count ? d[all[i + 1].pointIndex] - at : .infinity)
            let span = max(5, min(20, gap))
            return Candidate(maneuver: m, at: at, change: TurnDetector.headingChange(in: route, at: m.pointIndex, span: span) ?? 0)
        }
    }

    // MARK: Swaps to the other side of the street

    private static func withoutJogs(_ turns: [Candidate], route: Route, network: PathNetwork?) -> (kept: [Candidate], jogs: [Double]) {
        var result: [Candidate] = []
        var jogs: [Double] = []
        var i = 0
        while i < turns.count {
            let last = (i..<min(turns.count, i + 4)).last { j in
                j > i && turns[j].at - turns[i].at <= jogLength && turns[i...j].contains { $0.change < 0 } && turns[i...j].contains { $0.change > 0 }
                    && isJog(from: turns[i], to: turns[j], route: route, network: network)
            }
            if let last { jogs += turns[i...last].map(\.at); i = last + 1 } else { result.append(turns[i]); i += 1 }
        }
        return (result, jogs)
    }

    /// Whether the route between two turns only shifts sideways while the street goes on.
    private static func isJog(from a: Candidate, to b: Candidate, route: Route, network: PathNetwork?) -> Bool {
        guard a.maneuver.kind != .roundabout, b.maneuver.kind != .roundabout,
              let before = TurnDetector.point(in: route, atDistance: max(0, a.at - 25)),
              let start = TurnDetector.point(in: route, atDistance: a.at),
              let end = TurnDetector.point(in: route, atDistance: b.at),
              let after = TurnDetector.point(in: route, atDistance: min(route.distanceMeters, b.at + 25)),
              before.distance(to: start) > 5, end.distance(to: after) > 5 else { return false }
        let heading = before.bearing(to: start)
        guard abs(Angle.difference(from: heading, to: end.bearing(to: after))) <= 30 else { return false }
        let angle = Angle.difference(from: heading, to: start.bearing(to: end)) * .pi / 180
        let width = start.distance(to: end) * sin(angle)
        guard abs(width) <= jogWidth else { return false }
        if abs(width) <= 6 { return true }
        // A wider shift can also be a real dogleg, where the way ahead ends at a house. It is a
        // swap of sides only if the street also goes on where the runner came from.
        guard let network else { return false }
        return [15.0, 30, 45].allSatisfy { meters in
            guard b.at + meters + 5 < route.distanceMeters,
                  let here = TurnDetector.point(in: route, atDistance: b.at + meters),
                  let next = TurnDetector.point(in: route, atDistance: b.at + meters + 5) else { return false }
            let direction = here.bearing(to: next)
            let unshifted = here.moved(meters: -width, bearing: direction + 90)
            // The path found must be another one than the route itself.
            return network.hasPath(near: unshifted, within: 10, along: direction, butNotWithin: 3, of: here)
        }
    }

    // MARK: Turns, bends and forks

    /// The turn as it should be told, or nil when there is nothing to tell.
    private static func judge(_ turn: Candidate, route: Route, map: JunctionMap?, nextTurnClose: Bool) -> Candidate? {
        var turn = turn
        let kind = turn.maneuver.kind
        if kind == .roundabout || kind == .uTurn { return turn }
        guard let map else {
            if kind == .keepLeft || kind == .keepRight || kind == .straight { return turn }
            guard let seen = TurnKind.forHeadingChange(turn.change) else { return nil }
            turn.maneuver.kind = seen
            return turn
        }
        let fork = map.fork(at: turn.at)
        // Close before a real turn that turn is what counts, not which side to keep to.
        if abs(turn.change) < 60, !nextTurnClose || abs(turn.change) >= 35, let fork {
            turn.maneuver.kind = fork
            turn.maneuver.atFork = true
            return turn
        }
        guard let seen = TurnKind.forHeadingChange(turn.change) else { return nil }
        // A gentle bend with no other way to take needs no words.
        if abs(turn.change) < 60, !map.hasOtherWay(at: turn.at) { return nil }
        turn.maneuver.kind = seen
        return turn
    }
}

/// The junctions along a route and the ways that leave it there.
private struct JunctionMap {
    struct Junction {
        var at: Double
        /// Change of direction of the route here, positive to the right.
        var change: Double
        /// Changes of direction of the other ways on from here.
        var others: [Double]
    }

    let route: Route
    let network: PathNetwork
    private(set) var junctions: [Junction] = []

    init(route: Route, network: PathNetwork) {
        self.route = route
        self.network = network
        let finder = RouteSegments(route: route, origin: network.origin)
        for node in network.xy.indices where network.neighbors[node].count > 2 {
            for touch in Self.passes(finder.touches(near: network.xy[node], within: 6, low: 0, high: route.distanceMeters)) {
                let at = touch.along
                guard let before = TurnDetector.point(in: route, atDistance: max(0, at - 15)),
                      let here = TurnDetector.point(in: route, atDistance: at),
                      let after = TurnDetector.point(in: route, atDistance: min(route.distanceMeters, at + 25)),
                      before.distance(to: here) > 5, here.distance(to: after) > 5 else { continue }
                let heading = before.bearing(to: here)
                let others = network.neighbors[node].compactMap { link -> Double? in
                    // Ways that stay beside the route, such as the other pavement, are no choice.
                    guard network.kind(ofWay: link.way) != .driveway else { return nil }
                    let end = network.walk(from: node, to: link.node, meters: 30)
                    guard end.meters >= 15,
                          finder.touches(near: end.point, within: 10, low: at - 45, high: at + 45).isEmpty else { return nil }
                    let goal = LocalPlane.unproject(end.point, origin: network.origin)
                    return Angle.difference(from: heading, to: here.bearing(to: goal))
                }
                guard !others.isEmpty else { continue }
                junctions.append(Junction(at: at, change: Angle.difference(from: heading, to: here.bearing(to: after)), others: others))
            }
        }
        junctions.sort { $0.at < $1.at }
    }

    /// One touch for each time the route passes, the closest.
    private static func passes(_ touches: [(along: Double, distance: Double)]) -> [(along: Double, distance: Double)] {
        var result: [(along: Double, distance: Double)] = []
        for touch in touches.sorted(by: { $0.along < $1.along }) {
            if let last = result.last, touch.along - last.along < 30 {
                if touch.distance < last.distance { result[result.count - 1] = touch }
            } else {
                result.append(touch)
            }
        }
        return result
    }

    private func near(_ at: Double) -> [Junction] { junctions.filter { abs($0.at - at) <= 12 } }

    func hasOtherWay(at: Double) -> Bool { near(at).contains { $0.others.contains { abs($0) < 120 } } }

    /// Which side to keep to when another way leads on in much the same direction.
    func fork(at: Double) -> TurnKind? {
        near(at).sorted { abs($0.at - at) < abs($1.at - at) }.lazy.compactMap { side(of: $0) }.first
    }

    private func side(of j: Junction) -> TurnKind? {
        guard abs(j.change) < 75 else { return nil }
        let rivals = j.others.filter { other in
            abs(other) <= 75 && abs(other - j.change) <= 60
                // The way straight ahead is taken without asking, unless the other is about as straight.
                // Two ways to the same side always need telling apart.
                && (abs(other) <= abs(j.change) + 15 || (abs(j.change) >= 20 && other * j.change > 0))
        }
        guard !rivals.isEmpty else { return nil }
        if rivals.allSatisfy({ $0 < j.change }) { return .keepRight }
        if rivals.allSatisfy({ $0 > j.change }) { return .keepLeft }
        return .straight
    }

    /// Forks that no turn mentions yet, one for each place.
    func openForks(awayFrom told: [Double]) -> [(at: Double, kind: TurnKind)] {
        var result: [(at: Double, kind: TurnKind)] = []
        for j in junctions where !told.contains(where: { $0 > j.at - 20 && $0 < j.at + 35 }) {
            guard let kind = side(of: j), result.last.map({ j.at - $0.at > 30 }) ?? true else { continue }
            result.append((j.at, kind))
        }
        return result
    }

    /// The kind of way a turn leads onto, when it differs from the one before it.
    func newWay(at: Double) -> WayKind? {
        guard let after = way(at: at + 10), after != way(at: at - 10) else { return nil }
        return after
    }

    private func way(at: Double) -> WayKind? {
        guard let p = TurnDetector.point(in: route, atDistance: at),
              let edge = network.nearestEdge(to: LocalPlane.project(p, origin: network.origin), within: 5) else { return nil }
        return network.wayKind(ofEdge: edge.edge)
    }
}

extension PathNetwork {
    /// Follows a path away from a node for `meters`, going as straight as it can at each junction.
    func walk(from node: Int, to first: Int, meters: Double) -> (point: LocalPlane.XY, meters: Double) {
        var from = node, to = first, done = 0.0
        while true {
            let a = xy[from], b = xy[to]
            let length = hypot(b.x - a.x, b.y - a.y)
            if done + length >= meters, length > 0 {
                let f = (meters - done) / length
                return (LocalPlane.XY(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f), meters)
            }
            done += length
            let heading = atan2(b.x - a.x, b.y - a.y) * 180 / .pi
            let options = neighbors[to].filter { $0.node != from && $0.meters > 0 }.map { link -> (node: Int, bend: Double) in
                let c = xy[link.node]
                return (link.node, abs(Angle.difference(from: heading, to: atan2(c.x - b.x, c.y - b.y) * 180 / .pi)))
            }
            guard let next = options.min(by: { $0.bend < $1.bend }), next.bend < 100 else { return (b, done) }
            from = to
            to = next.node
        }
    }

    /// Whether a path runs near `p` in the given direction (or against it), leaving out paths
    /// that pass within `margin` meters of `other`.
    func hasPath(near p: GeoPoint, within radius: Double, along direction: Double, butNotWithin margin: Double, of other: GeoPoint) -> Bool {
        let here = LocalPlane.project(p, origin: origin), away = LocalPlane.project(other, origin: origin)
        return edgeIndices(near: here, within: radius).contains { e in
            let a = xy[edges[e].a], b = xy[edges[e].b]
            guard LocalPlane.distance(from: here, toSegment: a, b).distance <= radius,
                  LocalPlane.distance(from: away, toSegment: a, b).distance > margin else { return false }
            let bend = abs(Angle.difference(from: direction, to: atan2(b.x - a.x, b.y - a.y) * 180 / .pi))
            return min(bend, 180 - bend) <= 25
        }
    }
}
