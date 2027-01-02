import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The walkable paths around a route: footpaths, tracks and streets, from OpenStreetMap.
///
/// It is downloaded before the run (see `OverpassPaths`) and kept with the route, so the guide
/// can find a way to the route, or a new way back to it, without a network connection.
public struct PathNetwork: Codable, Sendable {
    /// The route it was downloaded for.
    public let routeID: UUID?
    /// The length of that route when it was downloaded, to notice when the route changed.
    public let routeMeters: Double
    public let createdAt: Date
    /// Node positions in millionths of a degree (about 10 cm), which keeps the file small.
    let lat: [Int32]
    let lon: [Int32]
    /// Each way is a list of node indices.
    let ways: [[Int32]]
    /// What each way is, for directions like "onto the footpath". Nil in files saved before 2027.
    let kinds: [WayKind]?

    // Worked out when the network is made or read.
    private(set) var origin = GeoPoint(latitude: 0, longitude: 0)
    private(set) var xy: [LocalPlane.XY] = []
    private(set) var neighbors: [[Link]] = []
    private(set) var edges: [(a: Int, b: Int)] = []
    private var edgeWays: [Int] = []
    private var grid: [Cell: [Int]] = [:]

    struct Link: Sendable { var node: Int; var meters: Double; var way: Int }
    struct Cell: Hashable, Sendable { var x: Int; var y: Int }
    private static let cellSize = 100.0

    private enum CodingKeys: String, CodingKey { case routeID, routeMeters, createdAt, lat, lon, ways, kinds }

    public init(routeID: UUID?, routeMeters: Double, createdAt: Date = Date(), nodes: [GeoPoint], ways: [[Int]], kinds: [WayKind]? = nil) {
        self.routeID = routeID
        self.routeMeters = routeMeters
        self.createdAt = createdAt
        lat = nodes.map { Int32(($0.latitude * 1_000_000).rounded()) }
        lon = nodes.map { Int32(($0.longitude * 1_000_000).rounded()) }
        self.ways = ways.map { $0.map(Int32.init) }
        self.kinds = kinds
        build()
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routeID = try c.decodeIfPresent(UUID.self, forKey: .routeID)
        routeMeters = try c.decodeIfPresent(Double.self, forKey: .routeMeters) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        lat = try c.decode([Int32].self, forKey: .lat)
        lon = try c.decode([Int32].self, forKey: .lon)
        ways = try c.decode([[Int32]].self, forKey: .ways)
        kinds = try c.decodeIfPresent([WayKind].self, forKey: .kinds)
        guard lat.count == lon.count else {
            throw DecodingError.dataCorruptedError(forKey: .lon, in: c, debugDescription: "lat and lon differ in length")
        }
        build()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(routeID, forKey: .routeID)
        try c.encode(routeMeters, forKey: .routeMeters)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(lat, forKey: .lat)
        try c.encode(lon, forKey: .lon)
        try c.encode(ways, forKey: .ways)
        try c.encodeIfPresent(kinds, forKey: .kinds)
    }

    public var nodeCount: Int { lat.count }
    public var isEmpty: Bool { edges.isEmpty }
    /// Whether it knows which ways are footpaths and steps.
    public var namesWays: Bool { kinds != nil }

    /// Whether it was made for this route as it is now.
    public func fits(_ route: Route) -> Bool {
        routeID == route.id && abs(routeMeters - route.distanceMeters) < max(50, route.distanceMeters * 0.03)
    }

    func node(_ i: Int) -> GeoPoint {
        GeoPoint(latitude: Double(lat[i]) / 1_000_000, longitude: Double(lon[i]) / 1_000_000)
    }

    private mutating func build() {
        guard !lat.isEmpty else { return }
        origin = node(0)
        xy = (0..<lat.count).map { LocalPlane.project(node($0), origin: origin) }
        neighbors = Array(repeating: [], count: lat.count)
        var seen = Set<Int>()
        for (w, way) in ways.enumerated() {
            for (p, q) in zip(way, way.dropFirst()) {
                let a = Int(p), b = Int(q)
                guard a != b, a >= 0, b >= 0, a < lat.count, b < lat.count else { continue }
                let key = min(a, b) * lat.count + max(a, b)
                guard seen.insert(key).inserted else { continue }
                let meters = hypot(xy[a].x - xy[b].x, xy[a].y - xy[b].y)
                neighbors[a].append(Link(node: b, meters: meters, way: w))
                neighbors[b].append(Link(node: a, meters: meters, way: w))
                let index = edges.count
                edges.append((a, b))
                edgeWays.append(w)
                for cell in cells(from: xy[a], to: xy[b]) { grid[cell, default: []].append(index) }
            }
        }
    }

    private func cell(_ p: LocalPlane.XY) -> Cell {
        Cell(x: Int((p.x / Self.cellSize).rounded(.down)), y: Int((p.y / Self.cellSize).rounded(.down)))
    }

    private func cells(from a: LocalPlane.XY, to b: LocalPlane.XY) -> [Cell] {
        let c0 = cell(LocalPlane.XY(x: min(a.x, b.x), y: min(a.y, b.y)))
        let c1 = cell(LocalPlane.XY(x: max(a.x, b.x), y: max(a.y, b.y)))
        var result: [Cell] = []
        for x in c0.x...c1.x { for y in c0.y...c1.y { result.append(Cell(x: x, y: y)) } }
        return result
    }

    func wayKind(ofEdge e: Int) -> WayKind? {
        kind(ofWay: edgeWays[e])
    }

    func kind(ofWay w: Int) -> WayKind? {
        guard let kinds, w < kinds.count else { return nil }
        return kinds[w]
    }

    /// The edges that may lie within `radius` meters of a point.
    func edgeIndices(near p: LocalPlane.XY, within radius: Double) -> Set<Int> {
        let reach = Int((radius / Self.cellSize).rounded(.up))
        let c = cell(p)
        var result = Set<Int>()
        for x in (c.x - reach)...(c.x + reach) {
            for y in (c.y - reach)...(c.y + reach) { result.formUnion(grid[Cell(x: x, y: y)] ?? []) }
        }
        return result
    }

    /// The closest path to a point, within `radius` meters.
    func nearestEdge(to p: LocalPlane.XY, within radius: Double) -> (edge: Int, fraction: Double, distance: Double)? {
        var best: (edge: Int, fraction: Double, distance: Double)?
        for e in edgeIndices(near: p, within: radius) {
            let (d, t) = LocalPlane.distance(from: p, toSegment: xy[edges[e].a], xy[edges[e].b])
            if d <= radius, best.map({ d < $0.distance }) ?? true { best = (e, t, d) }
        }
        return best
    }

    /// A way along the paths from `start` to the route, joining it somewhere between `low` and
    /// `high` meters along it.
    ///
    /// Each join is scored by the meters to walk there plus `skipWeight` times the meters of the
    /// route it leaves out (counted from `skipFrom`), and the lowest score wins. With a `heading`
    /// (compass degrees the runner is moving in) a way that starts by turning back costs more:
    /// a runner who left the route on purpose does not want to be sent straight back. Paths that
    /// run along the route within `avoiding` (meters along it) cost three times their length, so
    /// the way does not simply go back onto the stretch the runner left.
    public func detour(from start: GeoPoint, heading: Double? = nil, to route: Route, joinBetween low: Double, and high: Double,
                       skipWeight: Double = 0, skipFrom: Double = 0, avoiding: ClosedRange<Double>? = nil,
                       maxMeters: Double = 5000) -> Detour? {
        guard !edges.isEmpty, route.points.count > 1, high > low else { return nil }
        let here = LocalPlane.project(start, origin: origin)
        guard let snap = nearestEdge(to: here, within: 80) else { return nil }
        let (a, b) = edges[snap.edge]
        let onPath = LocalPlane.XY(x: xy[a].x + (xy[b].x - xy[a].x) * snap.fraction, y: xy[a].y + (xy[b].y - xy[a].y) * snap.fraction)
        let edgeLength = hypot(xy[b].x - xy[a].x, xy[b].y - xy[a].y)

        // Dijkstra from the point on the path, through both ends of its edge.
        var distance = [Double](repeating: .infinity, count: lat.count)
        var previous = [Int](repeating: -1, count: lat.count)
        var heap = MinHeap()
        for (end, along, away) in [(a, snap.fraction * edgeLength, b), (b, (1 - snap.fraction) * edgeLength, a)] {
            var cost = snap.distance + along
            if let heading, along > 3 || edgeLength > 3 {
                let target = along > 3 ? xy[end] : LocalPlane.XY(x: 2 * onPath.x - xy[away].x, y: 2 * onPath.y - xy[away].y)
                let bearing = atan2(target.x - onPath.x, target.y - onPath.y) * 180 / .pi
                if abs(Angle.difference(from: heading, to: bearing)) > 100 { cost += 300 }
            }
            if cost < distance[end] { distance[end] = cost; heap.push(cost, end) }
        }
        let finder = RouteSegments(route: route, origin: origin)
        var onAvoided: [Int: Bool] = [:]
        func avoided(_ n: Int) -> Bool {
            guard let avoiding else { return false }
            if let known = onAvoided[n] { return known }
            let value = !finder.touches(near: xy[n], within: 12, low: avoiding.lowerBound, high: avoiding.upperBound).isEmpty
            onAvoided[n] = value
            return value
        }
        var reached: [Int] = []
        while let (cost, n) = heap.pop() {
            guard cost <= distance[n], cost <= maxMeters else { continue }
            reached.append(n)
            for link in neighbors[n] {
                let next = cost + link.meters * (avoided(n) && avoided(link.node) ? 3 : 1)
                if next < distance[link.node] {
                    distance[link.node] = next
                    previous[link.node] = n
                    heap.push(next, link.node)
                }
            }
        }

        // Where the paths touch the route, within the stretch allowed.
        var best: (node: Int, along: Double, score: Double)?
        for n in reached {
            for touch in finder.touches(near: xy[n], within: 15, low: low, high: high) {
                let score = distance[n] + touch.distance + skipWeight * max(0, touch.along - skipFrom)
                if best.map({ score < $0.score }) ?? true { best = (n, touch.along, score) }
            }
        }
        guard let best else { return nil }

        var chain: [Int] = []
        var n = best.node
        while n >= 0 { chain.append(n); n = previous[n] }
        chain.reverse()
        var points = [start]
        let snapped = LocalPlane.unproject(onPath, origin: origin)
        if snapped.distance(to: start) > 2 { points.append(snapped) }
        points += chain.map(node)
        if let join = TurnDetector.point(in: route, atDistance: best.along), join.distance(to: points.last!) > 2 { points.append(join) }
        var meters = 0.0
        for (p, q) in zip(points, points.dropFirst()) { meters += p.distance(to: q) }
        return Detour(points: points, joinAlong: best.along, meters: meters)
    }
}

/// What a path is, as far as a runner can tell it from others at a fork.
public enum WayKind: Int, Codable, Sendable {
    case road = 0, footpath = 1, steps = 2
    /// Driveways and the lanes of parking lots, which nobody takes for the way on.
    case driveway = 3

    /// From OpenStreetMap's tags. A pavement beside a road counts as the road.
    init(tags: [String: String]) {
        switch tags["highway"] {
        case "steps": self = .steps
        case "footway", "path": self = ["sidewalk", "crossing"].contains(tags["footway"]) ? .road : .footpath
        case "service": self = ["driveway", "parking_aisle"].contains(tags["service"]) ? .driveway : .road
        default: self = .road
        }
    }
}

/// A way to the route along real paths.
public struct Detour: Equatable, Sendable {
    /// From the runner to the point where it joins the route.
    public var points: [GeoPoint]
    /// Meters along the route where it joins.
    public var joinAlong: Double
    /// Length of the way.
    public var meters: Double
}

/// The route's segments in a grid, to find quickly where a path comes close to it.
struct RouteSegments {
    let route: Route
    let xy: [LocalPlane.XY]
    var grid: [PathNetwork.Cell: [Int]] = [:]
    static let cellSize = 50.0

    init(route: Route, origin: GeoPoint) {
        self.route = route
        xy = route.points.map { LocalPlane.project($0.geoPoint, origin: origin) }
        for i in 0..<(xy.count - 1) {
            let a = xy[i], b = xy[i + 1]
            let c0 = Self.cell(LocalPlane.XY(x: min(a.x, b.x), y: min(a.y, b.y)))
            let c1 = Self.cell(LocalPlane.XY(x: max(a.x, b.x), y: max(a.y, b.y)))
            for x in c0.x...c1.x { for y in c0.y...c1.y { grid[PathNetwork.Cell(x: x, y: y), default: []].append(i) } }
        }
    }

    static func cell(_ p: LocalPlane.XY) -> PathNetwork.Cell {
        PathNetwork.Cell(x: Int((p.x / cellSize).rounded(.down)), y: Int((p.y / cellSize).rounded(.down)))
    }

    /// Points of the route within `radius` of `p` and between `low` and `high` meters along it,
    /// at most one per segment.
    func touches(near p: LocalPlane.XY, within radius: Double, low: Double, high: Double) -> [(along: Double, distance: Double)] {
        let c = Self.cell(p)
        let d = route.cumulativeDistances
        var result: [(Double, Double)] = []
        var checked = Set<Int>()
        for x in (c.x - 1)...(c.x + 1) {
            for y in (c.y - 1)...(c.y + 1) {
                for i in grid[PathNetwork.Cell(x: x, y: y)] ?? [] where checked.insert(i).inserted {
                    guard d[i + 1] >= low, d[i] <= high else { continue }
                    let (distance, t) = LocalPlane.distance(from: p, toSegment: xy[i], xy[i + 1])
                    let along = d[i] + (d[i + 1] - d[i]) * t
                    if distance <= radius, along >= low, along <= high { result.append((along, distance)) }
                }
            }
        }
        return result
    }
}

/// A small binary heap of (cost, node), cheapest first.
private struct MinHeap {
    private var items: [(Double, Int)] = []

    mutating func push(_ cost: Double, _ node: Int) {
        items.append((cost, node))
        var i = items.count - 1
        while i > 0 {
            let parent = (i - 1) / 2
            guard items[i].0 < items[parent].0 else { break }
            items.swapAt(i, parent)
            i = parent
        }
    }

    mutating func pop() -> (Double, Int)? {
        guard !items.isEmpty else { return nil }
        let top = items[0]
        let last = items.removeLast()
        if !items.isEmpty {
            items[0] = last
            var i = 0
            while true {
                let l = 2 * i + 1, r = l + 1
                var smallest = i
                if l < items.count, items[l].0 < items[smallest].0 { smallest = l }
                if r < items.count, items[r].0 < items[smallest].0 { smallest = r }
                guard smallest != i else { break }
                items.swapAt(i, smallest)
                i = smallest
            }
        }
        return top
    }
}

/// Downloads the paths around a route from OpenStreetMap through the Overpass API
/// (free, no key). The query and the parsing live here so they can be tested anywhere.
public enum OverpassPaths {
    public static let endpoint = URL(string: "https://overpass-api.de/api/interpreter")!

    /// Paths a runner may use: everything with a `highway` tag that is not a motorway or trunk
    /// road and is not closed to people on foot.
    static let highways = "footway|path|track|pedestrian|living_street|residential|service|unclassified|road|steps|cycleway|bridleway|"
        + "tertiary|tertiary_link|secondary|secondary_link|primary|primary_link"

    /// The query for every path within `radius` meters of the route.
    public static func query(around route: Route, radius: Int = 500) -> String {
        // A point every 150 m or so is plenty for a corridor this wide.
        let count = max(2, min(300, Int(route.distanceMeters / 150) + 2))
        let line = route.evenlySpacedIndices(count: count)
            .map { route.points[$0] }
            .map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }
            .joined(separator: ",")
        return """
        [out:json][timeout:90];
        way["highway"~"^(\(highways))$"]["access"!~"^(private|no)$"]["foot"!~"^(no|private)$"](around:\(radius),\(line));
        (._;>;);
        out body qt;
        """
    }

    /// A POST request for the query.
    public static func urlRequest(around route: Route, radius: Int = 500) -> URLRequest {
        urlRequest(query: query(around: route, radius: radius), timeout: 120)
    }

    static func urlRequest(query: String, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("RunTrack (running app)", forHTTPHeaderField: "User-Agent")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let body = "data=" + (query.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        request.httpBody = Data(body.utf8)
        return request
    }

    public enum Failure: Error, Equatable { case badResponse(String) }

    private struct Response: Decodable {
        struct Element: Decodable {
            var type: String
            var id: Int64
            var lat: Double?
            var lon: Double?
            var nodes: [Int64]?
            var tags: [String: String]?
        }
        var elements: [Element]
        var remark: String?
    }

    /// Reads Overpass's answer. Points of a path that only shape it and lie within `tolerance`
    /// meters of the line through their neighbors are dropped, so the file stays small.
    public static func parse(_ data: Data, for route: Route, tolerance: Double = 3) throws -> PathNetwork {
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw Failure.badResponse(text.isEmpty ? "empty answer" : text)
        }
        var position: [Int64: GeoPoint] = [:]
        var wayNodes: [[Int64]] = []
        var wayKinds: [WayKind] = []
        for e in response.elements {
            if e.type == "node", let lat = e.lat, let lon = e.lon {
                position[e.id] = GeoPoint(latitude: lat, longitude: lon)
            } else if e.type == "way", let nodes = e.nodes, nodes.count > 1 {
                wayNodes.append(nodes)
                wayKinds.append(WayKind(tags: e.tags ?? [:]))
            }
        }
        if wayNodes.isEmpty, let remark = response.remark { throw Failure.badResponse(remark) }

        // Nodes that must stay: ends of ways and nodes shared by several ways (junctions).
        var uses: [Int64: Int] = [:]
        for way in wayNodes {
            for id in way { uses[id, default: 0] += 1 }
            if let first = way.first { uses[first, default: 0] += 1 }
            if let last = way.last { uses[last, default: 0] += 1 }
        }
        let origin = route.points.first?.geoPoint ?? position.values.first ?? GeoPoint(latitude: 0, longitude: 0)
        var index: [Int64: Int] = [:]
        var nodes: [GeoPoint] = []
        var ways: [[Int]] = []
        var kinds: [WayKind] = []
        func indexOf(_ id: Int64) -> Int {
            if let i = index[id] { return i }
            index[id] = nodes.count
            nodes.append(position[id]!)
            return nodes.count - 1
        }
        for (way, kind) in zip(wayNodes, wayKinds) {
            let ids = way.filter { position[$0] != nil }
            guard ids.count > 1 else { continue }
            let xy = ids.map { LocalPlane.project(position[$0]!, origin: origin) }
            var keep = ids.map { (uses[$0] ?? 0) > 1 }
            keep[0] = true
            keep[ids.count - 1] = true
            // Douglas-Peucker between the nodes that must stay.
            let anchors = keep.indices.filter { keep[$0] }
            var stack = Array(zip(anchors, anchors.dropFirst()))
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
            kinds.append(kind)
            ways.append(ids.indices.filter { keep[$0] }.map { indexOf(ids[$0]) })
        }
        return PathNetwork(routeID: route.id, routeMeters: route.distanceMeters, nodes: nodes, ways: ways, kinds: kinds)
    }
}

extension LocalPlane {
    static func unproject(_ p: XY, origin: GeoPoint) -> GeoPoint {
        GeoPoint(latitude: origin.latitude + p.y / 111_195,
                 longitude: origin.longitude + p.x / (111_195 * cos(origin.latitude * .pi / 180)))
    }
}
