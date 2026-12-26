import CoreLocation
import Foundation
import MapKit
import RunTrackCore

/// Finds running routes. Used by the Routes tab, the Watch, and anything else that wants
/// "a route of X km from here", for example a training plan:
///
///     let routes = try await RoutePlanner.suggest(RouteRequest(start: here, distanceMeters: 8000, terrain: .rolling))
///
/// Where routes come from:
/// - Apple Maps walking directions by default. Free and needs no key. The planner invents a
///   loop by asking for directions through a few points on a circle that passes the start.
/// - openrouteservice (api.heigit.org) when a key is set (build setting ORS_API_KEY, or entered in the app).
///   Its paths come from OpenStreetMap and favour trails and parks, and it makes loops itself.
/// Heights come from open-meteo.com (free, no key) when the routing service gives none.
/// Where woods and fields are, and which ways are streets, comes from OpenStreetMap (see `OverpassGround`).
/// When the runner asks for a mix, loops are sent towards it and the closest matches come first.
enum RoutePlanner {
    enum PlanError: LocalizedError {
        case noRoute
        var errorDescription: String? { String(localized: "No route found from here. Try another distance or move the start.") }
    }

    /// The openrouteservice key, from Settings first, then from the build.
    static var openRouteServiceKey: String? {
        let entered = UserDefaults.standard.string(forKey: "openRouteServiceKey")?.trimmingCharacters(in: .whitespaces) ?? ""
        if !entered.isEmpty { return entered }
        let built = Bundle.main.object(forInfoDictionaryKey: "OpenRouteServiceKey") as? String ?? ""
        return built.isEmpty || built.hasPrefix("$(") ? nil : built
    }

    /// Routes found for a request, and a note for the runner when the usual source failed.
    struct Suggestions {
        var routes: [Route]
        var note: String?
    }

    /// Up to `count` routes for the request, best match first.
    static func suggest(_ request: RouteRequest, count: Int = 3) async throws -> [Route] {
        try await suggestions(request, count: count).routes
    }

    static func suggestions(_ request: RouteRequest, count: Int = 3) async throws -> Suggestions {
        var routes: [Route] = []
        var note: String?
        let wantsGround = !request.ground.isAny
        var plans: [LoopPlan]?
        if wantsGround, request.isOpenLoop,
           let land = await groundMap(OverpassGround.query(around: request.start, radius: request.distanceMeters / 3), origin: request.start, timeout: 25) {
            plans = land.loops(from: request.start, meters: request.distanceMeters, wish: request.ground, count: count + 1, turn: Double.random(in: 0..<15))
        }
        if let key = openRouteServiceKey {
            do {
                routes = try await openRouteService(request, key: key, count: count, plans: plans)
            } catch {
                note = String(localized: "openrouteservice did not answer (\(error.localizedDescription)), so these routes come from Apple Maps.")
            }
        }
        if routes.isEmpty {
            routes = try await appleMaps(request, count: count, plans: plans)
        }
        guard !routes.isEmpty else { throw PlanError.noRoute }
        var withHeights: [Route] = []
        for route in routes {
            var route = route.hasElevation ? route : await addElevation(to: route)
            route.name = RouteRanking.name(for: route)
            withHeights.append(route)
        }
        if wantsGround, let known = await withGround(withHeights) { withHeights = known }
        let chosen = RouteRanking.choose(withHeights, for: request, count: count)
        if wantsGround, let best = chosen.first {
            let remark: String?
            if let mix = best.ground {
                remark = request.ground.isMet(by: mix) ? nil : String(localized: "Nothing nearby quite matches the roads, woods and fields you asked for. This is the closest.")
            } else {
                remark = String(localized: "The map of woods and fields did not load, so these routes may not match what you asked for.")
            }
            note = [note, remark].compactMap { $0 }.joined(separator: "\n")
            if note?.isEmpty == true { note = nil }
        }
        return Suggestions(routes: chosen, note: note)
    }

    // MARK: Road, woods and fields

    /// The routes with how much of each is on roads, in woods and through fields.
    /// Nil when the map data did not load.
    static func withGround(_ routes: [Route]) async -> [Route]? {
        guard let origin = routes.first?.start,
              let map = await groundMap(OverpassGround.query(along: routes), origin: origin, timeout: 45), map.hasWays else { return nil }
        return routes.map { route in
            var route = route
            route.ground = map.mix(of: route)
            return route
        }
    }

    /// Asks OpenStreetMap, up to three times when its server is busy, which happens often.
    private static func groundMap(_ query: String, origin: GeoPoint, timeout: TimeInterval) async -> GroundMap? {
        for attempt in 0..<3 {
            guard let (data, response) = try? await URLSession.shared.data(for: OverpassGround.urlRequest(query, timeout: timeout)) else { return nil }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 { return try? OverpassGround.parse(data, origin: origin) }
            guard status == 429 || status == 504, attempt < 2 else { return nil }
            try? await Task.sleep(for: .seconds(attempt == 0 ? 3 : 8))
        }
        return nil
    }

    /// The route changed so that it passes these places, with the rest of it kept.
    /// `keeping` are places added before, which it goes on passing.
    static func bend(_ route: Route, through stops: [GeoPoint], keeping: [GeoPoint] = []) async throws -> Route {
        let key = openRouteServiceKey
        return try await RouteBend.bend(route, through: stops, keeping: keeping) { points in
            var way: Route?
            if let key, let first = points.first {
                let request = RouteRequest(start: first, distanceMeters: route.distanceMeters, terrain: .any, stops: Array(points.dropFirst()), returnToStart: false)
                way = try? await fetchOpenRouteService(request, key: key, seed: 0)
            }
            let found: Route
            if let way { found = way } else { found = try await appleMapsRoute(through: points, isLoop: false) }
            return found.hasElevation || !route.hasElevation ? found : await addElevation(to: found)
        }
    }

    /// The single best loop of about `kilometers` from where the runner is now.
    static func loopFromHere(kilometers: Double, terrain: Terrain = .any) async throws -> Route {
        guard let here = await CurrentLocation.fetch() else { throw CurrentLocation.Failure.unavailable }
        let routes = try await suggest(RouteRequest(start: GeoPoint(here), distanceMeters: kilometers * 1000, terrain: terrain))
        guard let best = routes.first else { throw PlanError.noRoute }
        return best
    }

    /// Loops come out within this share of the wanted length, or the planner tries again.
    private static let lengthTolerance = 0.06

    // MARK: openrouteservice

    /// Throws only when every request failed, with the first reason.
    private static func openRouteService(_ request: RouteRequest, key: String, count: Int, plans: [LoopPlan]?) async throws -> [Route] {
        let seeds = request.isOpenLoop ? Array(0..<(plans?.count ?? count)) : [0]
        var routes: [Route] = []
        var firstError: Error?
        await withTaskGroup(of: Result<Route, Error>.self) { group in
            for seed in seeds {
                group.addTask {
                    do {
                        guard let plans else { return .success(try await openRouteServiceRoute(request, key: key, seed: seed)) }
                        return .success(try await sizedLoop(plans[seed], request: request) { points in
                            var through = request
                            through.stops = Array(points.dropFirst().dropLast())
                            return try await fetchOpenRouteService(through, key: key, seed: 0)
                        })
                    } catch { return .failure(error) }
                }
            }
            for await result in group {
                switch result {
                case let .success(route): routes.append(route)
                case let .failure(error): if firstError == nil { firstError = error }
                }
            }
        }
        if routes.isEmpty, let firstError { throw firstError }
        return routes
    }

    /// One openrouteservice route. Its round trips only roughly match the length asked for, and
    /// dead ends are cut out afterwards, so a loop that misses is asked for once more, rescaled.
    private static func openRouteServiceRoute(_ request: RouteRequest, key: String, seed: Int) async throws -> Route {
        guard request.isOpenLoop else { return try await fetchOpenRouteService(request, key: key, seed: seed) }
        var asked = request
        var best: Route?
        for _ in 0..<2 {
            let route = try await fetchOpenRouteService(asked, key: key, seed: seed).withoutSpurs()
            if best.map({ closer(route, than: $0, to: request) }) ?? true { best = route }
            let ratio = RouteRanking.lengthRatio(route, request)
            if abs(ratio - 1) <= lengthTolerance { break }
            asked.distanceMeters = min(request.distanceMeters * 3, max(500, asked.distanceMeters / max(0.2, ratio)))
        }
        guard let best else { throw PlanError.noRoute }
        return best
    }

    private static func fetchOpenRouteService(_ request: RouteRequest, key: String, seed: Int) async throws -> Route {
        let (data, response) = try await URLSession.shared.data(for: OpenRouteService.urlRequest(for: request, apiKey: key, seed: seed))
        do {
            return try OpenRouteService.parse(data, isLoop: request.returnToStart)
        } catch {
            if let status = (response as? HTTPURLResponse)?.statusCode, status != 200,
               case OpenRouteService.Failure.badResponse(let message)? = error as? OpenRouteService.Failure {
                throw OpenRouteService.Failure.badResponse("HTTP \(status): \(message)")
            }
            throw error
        }
    }

    private static func closer(_ a: Route, than b: Route, to request: RouteRequest) -> Bool {
        abs(RouteRanking.lengthRatio(a, request) - 1) < abs(RouteRanking.lengthRatio(b, request) - 1)
    }

    // MARK: Apple Maps

    private static func appleMaps(_ request: RouteRequest, count: Int, plans: [LoopPlan]?) async throws -> [Route] {
        guard request.isOpenLoop else {
            return [try await appleMapsRoute(through: request.legs, isLoop: request.returnToStart)]
        }
        // A few more directions than needed, so the ones that come out the wrong length can be left out.
        let loops = plans ?? LoopShape.bearings(count: count + 1, seed: Double.random(in: 0..<360)).map {
            LoopPlan(bearing: $0, waypoints: LoopShape.waypoints(start: request.start, meters: request.distanceMeters, bearing: $0))
        }
        return await withTaskGroup(of: Route?.self) { group in
            for loop in loops {
                group.addTask { try? await sizedLoop(loop, request: request) { try await appleMapsRoute(through: $0, isLoop: true) } }
            }
            var routes: [Route] = []
            for await route in group { if let route { routes.append(route) } }
            return routes
        }
    }

    /// A loop heading off in one direction. Real paths wander and dead ends are cut out, so when
    /// a try comes out too long or too short, the circle is resized and tried again.
    private static func sizedLoop(_ loop: LoopPlan, request: RouteRequest, directions: ([GeoPoint]) async throws -> Route) async throws -> Route {
        let start = request.start
        var size = 1.0
        var best: Route?
        for _ in 0..<3 {
            let route = try await directions([start] + loop.scaled(by: size, from: start).waypoints + [start]).withoutSpurs()
            if best.map({ closer(route, than: $0, to: request) }) ?? true { best = route }
            let ratio = RouteRanking.lengthRatio(route, request)
            if abs(ratio - 1) <= lengthTolerance { break }
            size = min(3, max(300 / max(300, request.distanceMeters), size / max(0.2, ratio)))
        }
        guard let best else { throw PlanError.noRoute }
        return best
    }

    private static func appleMapsRoute(through stops: [GeoPoint], isLoop: Bool) async throws -> Route {
        var points: [RoutePoint] = []
        var maneuvers = [RouteManeuver(kind: .depart, pointIndex: 0)]
        for (from, to) in zip(stops, stops.dropFirst()) {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: from.coordinate))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.coordinate))
            request.transportType = .walking
            guard let leg = try await MKDirections(request: request).calculate().routes.first else { throw PlanError.noRoute }
            let coordinates = leg.polyline.coordinateList
            guard !coordinates.isEmpty else { continue }
            let offset = points.isEmpty ? 0 : points.count - 1
            if !points.isEmpty {
                // Where two legs meet the runner may have to turn.
                maneuvers.append(RouteManeuver(kind: .straight, pointIndex: offset))
            }
            points += (points.isEmpty ? coordinates : Array(coordinates.dropFirst())).map { RoutePoint(latitude: $0.latitude, longitude: $0.longitude) }
            var searchFrom = 0
            for step in leg.steps where !step.instructions.isEmpty {
                guard let first = step.polyline.coordinateList.first else { continue }
                // The step starts where its own line starts: find that point in the leg.
                var bestIndex = searchFrom, bestDistance = Double.infinity
                for i in searchFrom..<coordinates.count {
                    let d = GeoPoint(first).distance(to: GeoPoint(coordinates[i]))
                    if d < bestDistance { bestDistance = d; bestIndex = i }
                    if d < 1 { break }
                }
                searchFrom = bestIndex
                guard bestIndex > 0 else { continue }
                maneuvers.append(RouteManeuver(kind: .straight, pointIndex: offset + bestIndex, street: InstructionText.street(from: step.instructions)))
            }
        }
        guard points.count > 1 else { throw PlanError.noRoute }
        maneuvers.append(RouteManeuver(kind: .arrive, pointIndex: points.count - 1))
        // Apple Maps says where to turn but its wording is not ours: work out each turn from the shape.
        return Route(name: "", points: points, maneuvers: maneuvers, isLoop: isLoop, source: "Apple Maps").withClassifiedTurns().withMissingTurnsAdded()
    }

    // MARK: Elevation

    static func addElevation(to route: Route) async -> Route {
        let indices = route.evenlySpacedIndices(count: ElevationLookup.maxPointsPerRequest)
        let url = ElevationLookup.url(for: indices.map { route.points[$0].geoPoint })
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              let elevations = try? ElevationLookup.parse(data), elevations.count == indices.count else { return route }
        return route.withElevations(elevations, at: indices)
    }
}

extension MKPolyline {
    var coordinateList: [CLLocationCoordinate2D] {
        var list = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: pointCount)
        getCoordinates(&list, range: NSRange(location: 0, length: pointCount))
        return list
    }
}

extension GeoPoint {
    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}

extension Route {
    var coordinates: [CLLocationCoordinate2D] { points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) } }
}

/// One location fix, asking for permission first if needed.
@MainActor
final class CurrentLocation: NSObject, CLLocationManagerDelegate {
    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { String(localized: "Your location is not available. Check that RunTrack may use it in Settings.") }
    }

    private static var pending: [CurrentLocation] = []
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocationCoordinate2D?, Never>?

    static func fetch() async -> CLLocationCoordinate2D? {
        let request = CurrentLocation()
        pending.append(request)
        defer { pending.removeAll { $0 === request } }
        return await request.run()
    }

    private func run() async -> CLLocationCoordinate2D? {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.delegate = self
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .denied, .restricted: finish(nil)
            default: manager.requestLocation()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.finish(nil) }
        }
    }

    private func finish(_ coordinate: CLLocationCoordinate2D?) {
        continuation?.resume(returning: coordinate)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
            case .denied, .restricted: self.finish(nil)
            default: break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let coordinate = locations.last?.coordinate
        Task { @MainActor in self.finish(coordinate) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
