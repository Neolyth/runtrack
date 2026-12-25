import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How hilly a route should be.
public enum Terrain: String, Codable, CaseIterable, Sendable, Identifiable {
    case any, flat, rolling, hilly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .any: return L10n.tr("Any")
        case .flat: return L10n.tr("Flat")
        case .rolling: return L10n.tr("Rolling")
        case .hilly: return L10n.tr("Hilly")
        }
    }

    /// How well a route with this much climb per kilometer fits. Lower is better.
    func penalty(climbPerKilometer climb: Double) -> Double {
        switch self {
        case .any: return 0
        case .flat: return climb
        case .rolling: return abs(climb - 12)
        case .hilly: return max(0, 40 - climb)
        }
    }

    /// Describes a route's climb in words.
    public static func describe(climbPerKilometer climb: Double) -> String {
        switch englishDescription(climbPerKilometer: climb) {
        case "Flat": return L10n.tr("Flat")
        case "Rolling": return L10n.tr("Rolling")
        default: return L10n.tr("Hilly")
        }
    }

    static func englishDescription(climbPerKilometer climb: Double) -> String {
        switch climb {
        case ..<5: return "Flat"
        case ..<15: return "Rolling"
        default: return "Hilly"
        }
    }
}

/// What the runner asks for. This is the simple entry point for other features (like a
/// training plan) that want "a route of X km from here".
public struct RouteRequest: Codable, Equatable, Sendable {
    public var start: GeoPoint
    /// Wanted length in meters. With stops, the stops decide the length and this is a hint.
    public var distanceMeters: Double
    public var terrain: Terrain
    /// Places the route must pass, in order.
    public var stops: [GeoPoint]
    /// Back to the start at the end (otherwise it ends at the last stop).
    public var returnToStart: Bool
    /// How much road, woods and fields.
    public var ground: GroundWish

    public init(start: GeoPoint, distanceMeters: Double, terrain: Terrain = .any, stops: [GeoPoint] = [], returnToStart: Bool = true, ground: GroundWish = .any) {
        self.start = start
        self.distanceMeters = distanceMeters
        self.terrain = terrain
        self.stops = stops
        self.returnToStart = returnToStart
        self.ground = ground
    }

    /// Whether the planner has to invent the shape of the route.
    public var isOpenLoop: Bool { stops.isEmpty && returnToStart }

    /// The points to route through, start first.
    public var legs: [GeoPoint] {
        [start] + stops + (returnToStart ? [start] : [])
    }
}

/// Invents loop shapes: points on a circle that passes through the start.
public enum LoopShape {
    /// Paths are never straight, so a loop through points on a circle comes out about this
    /// much longer than the circle itself.
    public static let detourFactor = 1.3

    /// Turning points for a loop of about `meters`, heading off in compass direction `bearing`.
    /// The start itself is not included.
    public static func waypoints(start: GeoPoint, meters: Double, bearing: Double, count: Int = 3) -> [GeoPoint] {
        let radius = meters / detourFactor / (2 * .pi)
        let center = start.moved(meters: radius, bearing: bearing)
        // The start sits on the circle, opposite the bearing. Go round clockwise.
        let startAngle = Angle.normalized(bearing + 180)
        return (1...count).map { step in
            let angle = startAngle + 360 * Double(step) / Double(count + 1)
            return center.moved(meters: radius, bearing: angle)
        }
    }

    /// Which way to send each of `count` candidate loops, spread around the compass.
    public static func bearings(count: Int, seed: Double) -> [Double] {
        (0..<count).map { Angle.normalized(seed + 360 * Double($0) / Double(count)) }
    }
}

public enum RouteRanking {
    /// Best first: close to the wanted length, as hilly as asked, and on the ground asked for.
    public static func ranked(_ routes: [Route], for request: RouteRequest) -> [Route] {
        routes.sorted { score($0, request) < score($1, request) }
    }

    static func score(_ route: Route, _ request: RouteRequest) -> Double {
        // 10 % off the wanted length weighs like 10 m of climb per km too many or too few.
        let lengthError = request.isOpenLoop ? abs(route.distanceMeters - request.distanceMeters) / max(1, request.distanceMeters) * 100 : 0
        let terrain = route.hasElevation ? request.terrain.penalty(climbPerKilometer: route.climbPerKilometer) : 0
        // A third of the route on the wrong ground weighs like 13 % off the wanted length.
        let ground = route.ground.map { request.ground.miss($0) * 40 } ?? 0
        return lengthError + terrain + ground
    }

    /// The routes to show, best first. When some are close to the wanted length (within 15 %),
    /// only those: a 6.5 km request should not offer 8.3 km.
    public static func choose(_ routes: [Route], for request: RouteRequest, count: Int) -> [Route] {
        let ranked = ranked(routes, for: request)
        guard request.isOpenLoop else { return Array(ranked.prefix(count)) }
        let close = ranked.filter { abs(lengthRatio($0, request) - 1) <= 0.15 }
        return Array((close.isEmpty ? ranked : close).prefix(count))
    }

    /// Route length divided by the wanted length.
    public static func lengthRatio(_ route: Route, _ request: RouteRequest) -> Double {
        route.distanceMeters / max(1, request.distanceMeters)
    }

    /// A friendly name like "8.2 km rolling loop" ("Wellige Runde, 8,2 km" in German).
    public static func name(for route: Route, language: AppLanguage = .current) -> String {
        let climb = route.hasElevation ? Terrain.englishDescription(climbPerKilometer: route.climbPerKilometer) : nil
        switch language {
        case .english:
            let km = String(format: "%.1f km", route.distanceMeters / 1000)
            let kind = climb.map { $0.lowercased() + " " } ?? ""
            return "\(km) \(kind)\(route.isLoop ? "loop" : "route")"
        case .german:
            let km = String(format: "%.1f km", locale: Locale(identifier: "de_DE"), route.distanceMeters / 1000)
            let noun = route.isLoop ? "Runde" : "Strecke"
            let adjective: String
            switch climb {
            case "Flat"?: adjective = "Flache "
            case "Rolling"?: adjective = "Wellige "
            case "Hilly"?: adjective = "Hügelige "
            default: adjective = ""
            }
            return "\(adjective)\(noun), \(km)"
        }
    }
}

/// openrouteservice (by HeiGIT): free routing on OpenStreetMap paths, with a key.
/// Its round trips make loops of a wanted length by themselves, and it returns elevation.
public enum OpenRouteService {
    public enum Failure: Error, Equatable, LocalizedError {
        case badResponse(String)
        public var errorDescription: String? {
            switch self { case let .badResponse(message): return message }
        }
    }

    /// Profile used for running: hiking prefers trails and park paths.
    public static func profile(for terrain: Terrain) -> String {
        terrain == .flat ? "foot-walking" : "foot-hiking"
    }

    /// HeiGIT moved the service here from api.openrouteservice.org, which shut down in November 2026.
    /// Keys from the old address work unchanged.
    public static let baseURL = "https://api.heigit.org/openrouteservice"

    public static func urlRequest(for request: RouteRequest, apiKey: String, seed: Int) -> URLRequest {
        var url = URLRequest(url: URL(string: "\(baseURL)/v2/directions/\(profile(for: request.terrain))/geojson")!)
        url.httpMethod = "POST"
        url.setValue(apiKey, forHTTPHeaderField: "Authorization")
        url.setValue("application/json", forHTTPHeaderField: "Content-Type")
        url.setValue("application/json, application/geo+json", forHTTPHeaderField: "Accept")
        url.httpBody = body(for: request, seed: seed)
        url.timeoutInterval = 30
        return url
    }

    private struct Body: Encodable {
        struct Options: Encodable {
            struct RoundTrip: Encodable { let length: Int; let points: Int; let seed: Int }
            let round_trip: RoundTrip
        }
        let coordinates: [[Double]]
        let elevation = true
        let instructions = true
        let units = "m"
        let language = "en"
        let options: Options?
    }

    static func body(for request: RouteRequest, seed: Int) -> Data {
        let body: Body
        if request.isOpenLoop {
            body = Body(coordinates: [[request.start.longitude, request.start.latitude]],
                        options: .init(round_trip: .init(length: Int(request.distanceMeters), points: 4, seed: seed)))
        } else {
            body = Body(coordinates: request.legs.map { [$0.longitude, $0.latitude] }, options: nil)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(body)) ?? Data()
    }

    private struct Response: Decodable {
        /// Routing errors come as {"error": {"message": ...}}, the gateway's (bad key, quota) as {"error": "..."}.
        struct Failure: Decodable {
            let message: String?
            init(from decoder: Decoder) throws {
                if let text = try? decoder.singleValueContainer().decode(String.self) {
                    message = text
                } else {
                    struct Object: Decodable { let message: String? }
                    message = try Object(from: decoder).message
                }
            }
        }
        struct Feature: Decodable {
            struct Geometry: Decodable { let coordinates: [[Double]] }
            struct Properties: Decodable { let segments: [Segment]? }
            struct Segment: Decodable { let steps: [Step]? }
            struct Step: Decodable {
                let type: Int
                let name: String?
                let way_points: [Int]
                let exit_number: Int?
            }
            let geometry: Geometry
            let properties: Properties?
        }
        let features: [Feature]?
        let error: Failure?
        /// Some gateway answers carry only a top-level message.
        let message: String?
    }

    /// Turns a GeoJSON directions response into a route.
    public static func parse(_ data: Data, isLoop: Bool) throws -> Route {
        let response: Response
        do {
            response = try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw Failure.badResponse(L10n.tr("Unexpected answer from openrouteservice"))
        }
        if let error = response.error { throw Failure.badResponse(error.message ?? L10n.tr("Routing failed")) }
        if response.features == nil, let message = response.message { throw Failure.badResponse(message) }
        guard let feature = response.features?.first, feature.geometry.coordinates.count > 1 else {
            throw Failure.badResponse(L10n.tr("No route found"))
        }
        let points = feature.geometry.coordinates.compactMap { c -> RoutePoint? in
            guard c.count >= 2 else { return nil }
            return RoutePoint(latitude: c[1], longitude: c[0], elevation: c.count >= 3 ? c[2] : nil)
        }
        var maneuvers: [RouteManeuver] = []
        for segment in feature.properties?.segments ?? [] {
            for step in segment.steps ?? [] {
                guard let first = step.way_points.first, let kind = kind(forStepType: step.type) else { continue }
                // Only the very first departure and the last arrival matter on a route with stops.
                if kind == .depart, !maneuvers.isEmpty { continue }
                if kind == .arrive { maneuvers.removeAll { $0.kind == .arrive } }
                maneuvers.append(RouteManeuver(kind: kind, pointIndex: min(first, points.count - 1), street: step.name, exitNumber: step.exit_number))
            }
        }
        var route = Route(name: "", points: points, maneuvers: maneuvers, isLoop: isLoop, source: "openrouteservice")
        route.name = RouteRanking.name(for: route)
        return route
    }

    /// The instruction types of openrouteservice.
    static func kind(forStepType type: Int) -> TurnKind? {
        switch type {
        case 0: return .left
        case 1: return .right
        case 2: return .sharpLeft
        case 3: return .sharpRight
        case 4: return .slightLeft
        case 5: return .slightRight
        case 6: return .straight
        case 7: return .roundabout
        case 8: return nil // Leaving a roundabout: covered when entering it.
        case 9: return .uTurn
        case 10: return .arrive
        case 11: return .depart
        case 12: return .keepLeft
        case 13: return .keepRight
        default: return nil
        }
    }
}

/// open-meteo.com elevation: free, no key, up to 100 points per request.
public enum ElevationLookup {
    public static let maxPointsPerRequest = 100

    public static func url(for points: [GeoPoint]) -> URL {
        let latitudes = points.map { String(format: "%.5f", $0.latitude) }.joined(separator: ",")
        let longitudes = points.map { String(format: "%.5f", $0.longitude) }.joined(separator: ",")
        return URL(string: "https://api.open-meteo.com/v1/elevation?latitude=\(latitudes)&longitude=\(longitudes)")!
    }

    public static func parse(_ data: Data) throws -> [Double] {
        struct Response: Decodable { let elevation: [Double] }
        return try JSONDecoder().decode(Response.self, from: data).elevation
    }
}

/// Street names out of Apple Maps step instructions like "Turn right onto Main Street".
public enum InstructionText {
    public static func street(from instruction: String) -> String? {
        for marker in [" onto ", " on ", " auf ", " in die ", " in den ", " sur "] {
            if let range = instruction.range(of: marker, options: .backwards) {
                let name = instruction[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if !name.isEmpty { return name }
            }
        }
        return nil
    }
}
