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

    /// Up to `count` routes for the request, best match first.
    static func suggest(_ request: RouteRequest, count: Int = 3) async throws -> [Route] {
        var routes: [Route] = []
        if let key = openRouteServiceKey {
            routes = (try? await openRouteService(request, key: key, count: count)) ?? []
        }
        if routes.isEmpty {
            routes = try await appleMaps(request, count: count)
        }
        guard !routes.isEmpty else { throw PlanError.noRoute }
        var withHeights: [Route] = []
        for route in routes {
            var route = route.hasElevation ? route : await addElevation(to: route)
            route.name = RouteRanking.name(for: route)
            withHeights.append(route)
        }
        return Array(RouteRanking.ranked(withHeights, for: request).prefix(count))
    }

    /// The single best loop of about `kilometers` from where the runner is now.
    static func loopFromHere(kilometers: Double, terrain: Terrain = .any) async throws -> Route {
        guard let here = await CurrentLocation.fetch() else { throw CurrentLocation.Failure.unavailable }
        let routes = try await suggest(RouteRequest(start: GeoPoint(here), distanceMeters: kilometers * 1000, terrain: terrain))
        guard let best = routes.first else { throw PlanError.noRoute }
        return best
    }

    // MARK: openrouteservice

    private static func openRouteService(_ request: RouteRequest, key: String, count: Int) async throws -> [Route] {
        let seeds = request.isOpenLoop ? Array(0..<count) : [0]
        return try await withThrowingTaskGroup(of: Route?.self) { group in
            for seed in seeds {
                group.addTask {
                    let (data, _) = try await URLSession.shared.data(for: OpenRouteService.urlRequest(for: request, apiKey: key, seed: seed))
                    return try? OpenRouteService.parse(data, isLoop: request.returnToStart)
                }
            }
            var routes: [Route] = []
            for try await route in group { if let route { routes.append(route) } }
            return routes
        }
    }

    // MARK: Apple Maps

    private static func appleMaps(_ request: RouteRequest, count: Int) async throws -> [Route] {
        guard request.isOpenLoop else {
            return [try await appleMapsRoute(through: request.legs, isLoop: request.returnToStart)]
        }
        let bearings = LoopShape.bearings(count: count, seed: Double.random(in: 0..<360))
        return await withTaskGroup(of: Route?.self) { group in
            for bearing in bearings {
                group.addTask { try? await appleMapsLoop(from: request.start, meters: request.distanceMeters, bearing: bearing) }
            }
            var routes: [Route] = []
            for await route in group { if let route { routes.append(route) } }
            return routes
        }
    }

    /// A loop heading off in one direction. Real paths wander, so when the first try comes out
    /// too long or too short, the circle is resized once.
    private static func appleMapsLoop(from start: GeoPoint, meters: Double, bearing: Double) async throws -> Route {
        var circle = meters
        var best: Route?
        for _ in 0..<2 {
            let route = try await appleMapsRoute(through: [start] + LoopShape.waypoints(start: start, meters: circle, bearing: bearing) + [start], isLoop: true)
            if best == nil || abs(route.distanceMeters - meters) < abs(best!.distanceMeters - meters) { best = route }
            let error = route.distanceMeters / meters
            if abs(error - 1) < 0.1 { break }
            circle *= meters / max(1, route.distanceMeters)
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
        return Route(name: "", points: points, maneuvers: maneuvers, isLoop: isLoop, source: "Apple Maps").withClassifiedTurns()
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
