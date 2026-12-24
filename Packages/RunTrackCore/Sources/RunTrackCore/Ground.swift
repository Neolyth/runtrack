import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What a stretch of a route runs through.
public enum GroundKind: String, Codable, CaseIterable, Sendable, Identifiable {
    /// On or right beside a street with cars.
    case road
    /// A path or track among trees.
    case woods
    /// A path or track through farmland, meadows or heath.
    case fields
    /// Everything else away from cars: parks, paths between houses, along water.
    case other

    public var id: String { rawValue }

    /// The kinds the runner can ask for.
    public static let choices: [GroundKind] = [.road, .woods, .fields]

    public var title: String {
        switch self {
        case .road: return L10n.tr("Roads")
        case .woods: return L10n.tr("Woods")
        case .fields: return L10n.tr("Fields")
        case .other: return L10n.tr("Parks & paths")
        }
    }
}

/// How much of one kind of ground the runner wants.
public enum GroundAmount: String, Codable, CaseIterable, Sendable, Identifiable {
    case any, little, half, mostly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .any: return L10n.tr("Any")
        case .little: return L10n.tr("Little")
        case .half: return L10n.tr("Half")
        case .mostly: return L10n.tr("Mostly")
        }
    }

    /// The shares of the route that count as what was asked for.
    var wanted: ClosedRange<Double> {
        switch self {
        case .any: return 0...1
        case .little: return 0...0.15
        case .half: return 0.4...0.6
        case .mostly: return 0.7...1
        }
    }

    /// How far a share is from what was asked for, 0 when it fits.
    func miss(_ share: Double) -> Double {
        max(0, wanted.lowerBound - share, share - wanted.upperBound)
    }
}

/// How much road, woods and fields the runner asks for.
public struct GroundWish: Codable, Equatable, Hashable, Sendable {
    public var road: GroundAmount
    public var woods: GroundAmount
    public var fields: GroundAmount

    public init(road: GroundAmount = .any, woods: GroundAmount = .any, fields: GroundAmount = .any) {
        self.road = road
        self.woods = woods
        self.fields = fields
    }

    public static let any = GroundWish()
    public var isAny: Bool { self == .any }

    public subscript(kind: GroundKind) -> GroundAmount {
        get {
            switch kind {
            case .road: return road
            case .woods: return woods
            case .fields: return fields
            case .other: return .any
            }
        }
        set {
            switch kind {
            case .road: road = newValue
            case .woods: woods = newValue
            case .fields: fields = newValue
            case .other: break
            }
        }
    }

    /// How far a route's mix is from the wish: 0 fits, 1 is as far off as one kind can be.
    public func miss(_ mix: GroundMix) -> Double {
        GroundKind.choices.reduce(0) { $0 + self[$1].miss(mix[$1]) }
    }

    /// Whether a mix is close enough to be called what the runner asked for.
    public func isMet(by mix: GroundMix) -> Bool { miss(mix) <= 0.15 }
}

/// The shares (0...1) of a route on each kind of ground. They add up to 1.
public struct GroundMix: Codable, Equatable, Hashable, Sendable {
    public var road: Double
    public var woods: Double
    public var fields: Double
    public var other: Double

    public init(road: Double = 0, woods: Double = 0, fields: Double = 0, other: Double = 0) {
        self.road = road
        self.woods = woods
        self.fields = fields
        self.other = other
    }

    /// The mix of evenly spaced samples. Nil when there are none.
    public init?(_ samples: [GroundKind]) {
        guard !samples.isEmpty else { return nil }
        let share = { (kind: GroundKind) in Double(samples.filter { $0 == kind }.count) / Double(samples.count) }
        self.init(road: share(.road), woods: share(.woods), fields: share(.fields), other: share(.other))
    }

    public subscript(kind: GroundKind) -> Double {
        switch kind {
        case .road: return road
        case .woods: return woods
        case .fields: return fields
        case .other: return other
        }
    }

    /// Whole percentages that add up to exactly 100, for showing.
    public var percentages: [(kind: GroundKind, percent: Int)] {
        let exact = GroundKind.allCases.map { (kind: $0, value: max(0, self[$0]) * 100) }
        var whole = exact.map { Int($0.value) }
        let left = 100 - whole.reduce(0, +)
        let byRemainder = exact.indices.sorted { exact[$0].value - Double(whole[$0]) > exact[$1].value - Double(whole[$1]) }
        for i in byRemainder.prefix(max(0, min(left, whole.count))) { whole[i] += 1 }
        return zip(exact, whole).map { ($0.kind, $1) }
    }
}

/// Woods and fields from OpenStreetMap, and optionally the streets and paths, for an area.
public struct GroundMap: Sendable {
    /// An outline. A place is inside when it crosses the outlines an odd number of times, so
    /// clearings (inner rings) come out right without knowing which ring is which.
    struct Area: Sendable {
        var kind: GroundKind
        var segments: [(LocalPlane.XY, LocalPlane.XY)]
        var min: LocalPlane.XY
        var max: LocalPlane.XY

        func contains(_ p: LocalPlane.XY) -> Bool {
            guard p.x >= min.x, p.x <= max.x, p.y >= min.y, p.y <= max.y else { return false }
            var inside = false
            for (a, b) in segments where (a.y > p.y) != (b.y > p.y) {
                if p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x { inside.toggle() }
            }
            return inside
        }
    }

    struct WaySegment: Sendable {
        var a: LocalPlane.XY
        var b: LocalPlane.XY
        var isRoad: Bool
    }

    let origin: GeoPoint
    var areas: [Area] = []
    private(set) var ways: [WaySegment] = []
    private var grid: [PathNetwork.Cell: [Int]] = [:]
    private static let cellSize = 60.0
    /// How far a route may lie from the path it follows: Apple's map and OpenStreetMap differ a little.
    static let reach = 25.0

    init(origin: GeoPoint) { self.origin = origin }

    public var hasWays: Bool { !ways.isEmpty }

    mutating func addWay(_ line: [GeoPoint], isRoad: Bool) {
        let xy = line.map { LocalPlane.project($0, origin: origin) }
        for (a, b) in zip(xy, xy.dropFirst()) {
            let index = ways.count
            ways.append(WaySegment(a: a, b: b, isRoad: isRoad))
            let c0 = Self.cell(min(a.x, b.x), min(a.y, b.y)), c1 = Self.cell(max(a.x, b.x), max(a.y, b.y))
            for x in c0.x...c1.x { for y in c0.y...c1.y { grid[PathNetwork.Cell(x: x, y: y), default: []].append(index) } }
        }
    }

    mutating func addArea(_ kind: GroundKind, rings: [[GeoPoint]]) {
        let lines = rings.map { $0.map { LocalPlane.project($0, origin: origin) } }
        let all = lines.flatMap { $0 }
        guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max() else { return }
        areas.append(Area(kind: kind, segments: lines.flatMap { Array(zip($0, $0.dropFirst())) },
                          min: .init(x: x0, y: y0), max: .init(x: x1, y: y1)))
    }

    private static func cell(_ x: Double, _ y: Double) -> PathNetwork.Cell {
        PathNetwork.Cell(x: Int((x / cellSize).rounded(.down)), y: Int((y / cellSize).rounded(.down)))
    }

    /// Woods, fields or neither, whatever path or street leads through.
    func cover(at p: LocalPlane.XY) -> GroundKind {
        var result = GroundKind.other
        for area in areas where area.kind != result && area.contains(p) {
            // A wood mapped inside a field is still a wood.
            if area.kind == .woods { return .woods }
            result = area.kind
        }
        return result
    }

    public func cover(at p: GeoPoint) -> GroundKind { cover(at: LocalPlane.project(p, origin: origin)) }

    /// Whether someone at `p`, moving in direction `d`, is on a street. Of the ways close by, the
    /// one that is near and runs the same way counts, so a street that is only crossed does not.
    private func isOnRoad(_ p: LocalPlane.XY, direction d: LocalPlane.XY) -> Bool {
        let c = Self.cell(p.x, p.y)
        var best: (cost: Double, isRoad: Bool)?
        var checked = Set<Int>()
        for x in (c.x - 1)...(c.x + 1) {
            for y in (c.y - 1)...(c.y + 1) {
                for i in grid[PathNetwork.Cell(x: x, y: y)] ?? [] where checked.insert(i).inserted {
                    let way = ways[i]
                    let distance = LocalPlane.distance(from: p, toSegment: way.a, way.b).distance
                    guard distance <= Self.reach else { continue }
                    let w = LocalPlane.XY(x: way.b.x - way.a.x, y: way.b.y - way.a.y)
                    let lengths = hypot(w.x, w.y) * hypot(d.x, d.y)
                    let across = lengths > 0 ? abs(w.x * d.y - w.y * d.x) / lengths : 0
                    let cost = distance + 20 * across
                    if best.map({ cost < $0.cost }) ?? true { best = (cost, way.isRoad) }
                }
            }
        }
        return best?.isRoad ?? false
    }

    /// The kind of ground every `step` meters along a route.
    public func samples(along route: Route, step: Double = 25) -> [GroundKind] {
        let d = route.cumulativeDistances
        guard route.points.count > 1, let total = d.last, total > 0 else { return [] }
        let xy = route.points.map { LocalPlane.project($0.geoPoint, origin: origin) }
        let count = max(1, Int((total / step).rounded()))
        var result: [GroundKind] = []
        var i = 0
        for n in 0..<count {
            let at = (Double(n) + 0.5) * total / Double(count)
            while i < d.count - 2, d[i + 1] < at { i += 1 }
            let a = xy[i], b = xy[i + 1]
            let f = d[i + 1] > d[i] ? (at - d[i]) / (d[i + 1] - d[i]) : 0
            let p = LocalPlane.XY(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            let onRoad = isOnRoad(p, direction: LocalPlane.XY(x: b.x - a.x, y: b.y - a.y))
            result.append(onRoad ? .road : cover(at: p))
        }
        return result
    }

    /// The route's mix. Nil without streets and paths: roads cannot be told apart then.
    public func mix(of route: Route) -> GroundMix? {
        hasWays ? GroundMix(samples(along: route)) : nil
    }

    // MARK: Steering loops

    /// Turning points for `count` loops that head for the ground the runner wants.
    ///
    /// Tries circles in many directions, moves each turning point a little if there is better
    /// ground close by, and keeps the best ones that head off in clearly different directions.
    public func loops(from start: GeoPoint, meters: Double, wish: GroundWish, count: Int, turn: Double = 0) -> [LoopPlan] {
        let directions = 24
        var plans: [(plan: LoopPlan, miss: Double)] = []
        for n in 0..<directions {
            let bearing = Angle.normalized(turn + 360 * Double(n) / Double(directions))
            let circle = LoopShape.waypoints(start: start, meters: meters, bearing: bearing)
            let radius = meters / LoopShape.detourFactor / (2 * .pi)
            let points = circle.map { better(than: $0, within: radius * 0.4, wish: wish) }
            plans.append((LoopPlan(bearing: bearing, waypoints: points), miss([start] + points + [start], wish)))
        }
        plans.sort { $0.miss < $1.miss }
        var chosen: [LoopPlan] = []
        for apart in [60.0, 30, 0] {
            for (plan, _) in plans where chosen.count < count && !chosen.contains(plan) {
                if chosen.allSatisfy({ abs(Angle.difference(from: $0.bearing, to: plan.bearing)) >= apart }) { chosen.append(plan) }
            }
        }
        return chosen
    }

    /// How far the land along a line of corners is from the wish. Which streets the route will
    /// use is not known yet: land that is neither woods nor fields counts as road.
    private func miss(_ corners: [GeoPoint], _ wish: GroundWish) -> Double {
        var kinds: [GroundKind] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            let n = max(4, Int(a.distance(to: b) / 100))
            for i in 0..<n {
                let f = (Double(i) + 0.5) / Double(n)
                let kind = cover(at: GeoPoint(latitude: a.latitude + (b.latitude - a.latitude) * f, longitude: a.longitude + (b.longitude - a.longitude) * f))
                kinds.append(kind == .other ? .road : kind)
            }
        }
        return GroundMix(kinds).map(wish.miss) ?? 0
    }

    /// The nearest place to `p` on ground the runner asked for much of, or `p` when there is none.
    private func better(than p: GeoPoint, within radius: Double, wish: GroundWish) -> GeoPoint {
        func good(_ q: GeoPoint) -> Bool {
            let kind = cover(at: q) == .other ? GroundKind.road : cover(at: q)
            switch wish[kind] {
            case .half, .mostly: return true
            case .little: return false
            // Land nobody asked about is fine unless something else is wanted.
            case .any: return !GroundKind.choices.contains { wish[$0] == .mostly || wish[$0] == .half }
            }
        }
        if good(p) { return p }
        for ring in 1...3 {
            for n in 0..<8 {
                let q = p.moved(meters: radius * Double(ring) / 3, bearing: Double(n) * 45)
                if good(q) { return q }
            }
        }
        return p
    }
}

/// A loop to ask directions for.
public struct LoopPlan: Equatable, Sendable {
    public var bearing: Double
    public var waypoints: [GeoPoint]

    public init(bearing: Double, waypoints: [GeoPoint]) {
        self.bearing = bearing
        self.waypoints = waypoints
    }

    /// The same loop made bigger or smaller around its start.
    public func scaled(by factor: Double, from start: GeoPoint) -> LoopPlan {
        LoopPlan(bearing: bearing, waypoints: waypoints.map {
            start.moved(meters: start.distance(to: $0) * factor, bearing: start.bearing(to: $0))
        })
    }
}

/// Downloads woods, fields, streets and paths from OpenStreetMap through the Overpass API.
public enum OverpassGround {
    static let woods = #"["landuse"="forest"]"#
    static let naturalWoods = #"["natural"="wood"]"#
    static let fields = #"["landuse"~"^(farmland|meadow|orchard|vineyard)$"]"#
    static let naturalFields = #"["natural"~"^(grassland|heath|scrub)$"]"#
    private static let covers = [woods, naturalWoods, fields, naturalFields]

    /// Streets with cars. Everything else with a `highway` tag is a path or track.
    static let roads: Set<String> = [
        "motorway", "motorway_link", "trunk", "trunk_link", "primary", "primary_link", "secondary", "secondary_link",
        "tertiary", "tertiary_link", "unclassified", "residential", "living_street", "road", "service",
    ]

    /// Everything needed to tell what these routes run through: streets and paths beside them,
    /// woods and fields whose edge comes near them, and those that contain the start (a route
    /// that never comes near the edge of a wood is inside it from start to finish).
    public static func query(along routes: [Route]) -> String {
        var parts: [String] = []
        for route in routes {
            guard let start = route.start else { continue }
            let count = max(2, min(400, Int(route.distanceMeters / 60) + 2))
            // Cutting corners between the points moves the line by less than half their spacing.
            let spacing = route.distanceMeters / Double(count - 1)
            let line = route.evenlySpacedIndices(count: count).map { coordinate(route.points[$0].geoPoint) }.joined(separator: ",")
            let near = Int(spacing / 2 + 30)
            parts.append("way[\"highway\"](around:\(near),\(line));")
            for cover in covers {
                parts.append("way\(cover)(around:\(near),\(line));")
                parts.append("rel[\"type\"=\"multipolygon\"]\(cover)(around:\(near),\(line));")
            }
            parts.append(containing(start))
        }
        return "[out:json][timeout:40];\n(\n" + parts.joined(separator: "\n") + "\n)->.all;\n" + output
    }

    /// The woods and fields within `radius` meters of a place, for steering loops. Small ones are
    /// left out: they would not change where to go, and there can be thousands.
    public static func query(around center: GeoPoint, radius: Double) -> String {
        let north = center.moved(meters: radius, bearing: 0).latitude, south = center.moved(meters: radius, bearing: 180).latitude
        let east = center.moved(meters: radius, bearing: 90).longitude, west = center.moved(meters: radius, bearing: 270).longitude
        let box = String(format: "%.5f,%.5f,%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), south, west, north, east)
        let outline = Int(max(400, radius / 4))
        var parts: [String] = []
        for cover in covers {
            parts.append("way\(cover)(\(box))(if:length()>\(outline));")
            parts.append("rel[\"type\"=\"multipolygon\"]\(cover)(\(box));")
        }
        parts.append(containing(center))
        return "[out:json][timeout:25];\n(\n" + parts.joined(separator: "\n") + "\n)->.all;\n" + output
    }

    /// Relations need the full form: with `tags` Overpass leaves out their members, and so their outline.
    private static let output = "way.all;\nout tags geom qt;\nrel.all;\nout geom qt;\n"

    private static func containing(_ p: GeoPoint) -> String {
        "is_in(\(coordinate(p)))->.here;\n" + covers.map { "way(pivot.here)\($0);\nrel(pivot.here)\($0);" }.joined(separator: "\n")
    }

    private static func coordinate(_ p: GeoPoint) -> String {
        String(format: "%.5f,%.5f", locale: Locale(identifier: "en_US_POSIX"), p.latitude, p.longitude)
    }

    public static func urlRequest(_ query: String, timeout: TimeInterval) -> URLRequest {
        OverpassPaths.urlRequest(query: query, timeout: timeout)
    }

    private struct Response: Decodable {
        struct Point: Decodable { var lat: Double; var lon: Double }
        struct Member: Decodable {
            var type: String
            /// Has gaps (null) where Overpass leaves a point out.
            var geometry: [Point?]?
        }
        struct Element: Decodable {
            var type: String
            var id: Int64
            var tags: [String: String]?
            var geometry: [Point?]?
            var members: [Member]?
        }
        var elements: [Element]
        var remark: String?
    }

    public static func parse(_ data: Data, origin: GeoPoint) throws -> GroundMap {
        guard let response = try? JSONDecoder().decode(Response.self, from: data) else {
            throw OverpassPaths.Failure.badResponse(String(decoding: data.prefix(200), as: UTF8.self))
        }
        // Overpass reports running out of time or memory here, with only part of the answer.
        if let remark = response.remark, remark.contains("error") { throw OverpassPaths.Failure.badResponse(remark) }
        let points = { (line: [Response.Point?]?) in
            (line ?? []).compactMap { $0.map { GeoPoint(latitude: $0.lat, longitude: $0.lon) } }
        }
        var map = GroundMap(origin: origin)
        var seen = Set<String>()
        for e in response.elements where seen.insert("\(e.type)\(e.id)").inserted {
            let tags = e.tags ?? [:]
            if e.type == "way", let highway = tags["highway"] {
                // A pavement mapped on its own still runs along a street.
                let isPavement = tags["footway"] == "sidewalk" || tags["path"] == "sidewalk" || tags["cycleway"] == "sidewalk"
                map.addWay(points(e.geometry), isRoad: roads.contains(highway) || isPavement)
            } else if let kind = kind(of: tags) {
                let rings = e.type == "way" ? [points(e.geometry)] : (e.members ?? []).filter { $0.type == "way" }.map { points($0.geometry) }
                map.addArea(kind, rings: rings)
            }
        }
        return map
    }

    static func kind(of tags: [String: String]) -> GroundKind? {
        if tags["landuse"] == "forest" || tags["natural"] == "wood" { return .woods }
        if ["farmland", "meadow", "orchard", "vineyard"].contains(tags["landuse"] ?? "") { return .fields }
        if ["grassland", "heath", "scrub"].contains(tags["natural"] ?? "") { return .fields }
        return nil
    }
}
