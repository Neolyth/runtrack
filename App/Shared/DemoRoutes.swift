import Foundation
import RunTrackCore

/// Made-up routes through a Berlin park, for demo mode screenshots.
enum DemoRoutes {
    static let start = GeoPoint(latitude: 52.5145, longitude: 13.3501)

    /// About 5.5 km round the Tiergarten.
    static let parkLoop: Route = {
        let corners: [(Double, Double, String?)] = [
            (52.5145, 13.3501, nil),
            (52.5160, 13.3735, "Straße des 17. Juni"),
            (52.5112, 13.3742, "Ebertstraße"),
            (52.5097, 13.3610, "Tiergartenstraße"),
            (52.5086, 13.3452, "Hofjägerallee"),
            (52.5124, 13.3402, "Großer Weg"),
            (52.5145, 13.3501, nil),
        ]
        var points: [RoutePoint] = []
        var maneuvers = [RouteManeuver(kind: .depart, pointIndex: 0, street: "Straße des 17. Juni")]
        for (index, (a, b)) in zip(corners, corners.dropFirst()).enumerated() {
            let from = GeoPoint(latitude: a.0, longitude: a.1), to = GeoPoint(latitude: b.0, longitude: b.1)
            let steps = max(2, Int(from.distance(to: to) / 15))
            if index > 0 {
                maneuvers.append(RouteManeuver(kind: .right, pointIndex: points.count - 1, street: a.2))
            }
            for step in (index == 0 ? 0 : 1)...steps {
                let f = Double(step) / Double(steps)
                // A gentle bend in each straight, like a real park path.
                let bend = sin(f * .pi) * 0.00025 * (index % 2 == 0 ? 1 : -1)
                let lat = from.latitude + (to.latitude - from.latitude) * f + bend
                let lon = from.longitude + (to.longitude - from.longitude) * f
                let distance = Double(points.count) * 15
                points.append(RoutePoint(latitude: lat, longitude: lon, elevation: 36 + 6 * sin(distance / 700) + 3 * sin(distance / 190)))
            }
        }
        maneuvers.append(RouteManeuver(kind: .arrive, pointIndex: points.count - 1))
        var route = Route(name: "", points: points, maneuvers: maneuvers, isLoop: true, source: "Demo").withClassifiedTurns()
        route.name = String(localized: "Tiergarten loop")
        route.ground = GroundMix(road: 0.22, woods: 0.61, other: 0.17)
        return route
    }()

    /// Three choices for the planner screen.
    static var candidates: [Route] {
        let hilly = variant(of: parkLoop, rotation: 135, scale: 1.12, hills: 2.6, name: "")
        let river = variant(of: parkLoop, rotation: 250, scale: 0.92, hills: 0.4, name: "")
        return [parkLoop, hilly, river].map { route in
            var route = route
            if route.source == "Demo-variant" {
                route.name = RouteRanking.name(for: route)
                route.ground = GroundMix(road: 0.34, woods: 0.28, fields: 0.31, other: 0.07)
            }
            return route
        }
    }

    static var saved: [Route] {
        var long = variant(of: parkLoop, rotation: 135, scale: 1.6, hills: 3, name: String(localized: "Sunday long run"))
        long.createdAt = Date().addingTimeInterval(-86_400 * 9)
        var short = variant(of: parkLoop, rotation: 300, scale: 0.75, hills: 0.5, name: String(localized: "Before-work 4k"))
        short.createdAt = Date().addingTimeInterval(-86_400 * 3)
        return [parkLoop, short, long]
    }

    private static func variant(of route: Route, rotation: Double, scale: Double, hills: Double, name: String) -> Route {
        let points = route.points.map { p -> RoutePoint in
            let distance = start.distance(to: p.geoPoint) * scale
            let bearing = start.bearing(to: p.geoPoint) + rotation
            let moved = distance > 0.5 ? start.moved(meters: distance, bearing: bearing) : start
            let e = p.elevation.map { 36 + ($0 - 36) * hills }
            return RoutePoint(latitude: moved.latitude, longitude: moved.longitude, elevation: e)
        }
        return Route(name: name, points: points, maneuvers: route.maneuvers, isLoop: true, source: "Demo-variant").withClassifiedTurns()
    }

    /// A runner part-way round the park loop, about 150 m before a turn.
    static func guideInProgress() -> (guide: RouteGuide, fixes: [TrackPoint]) {
        let route = parkLoop
        var guide = RouteGuide(route: route)
        let target = route.turns.count > 1 ? route.distance(of: route.turns[1]) - 150 : route.distanceMeters / 2
        var fixes: [TrackPoint] = []
        let startTime = Date().addingTimeInterval(-target / 3)
        var meters = 0.0
        var index = 0
        while meters <= target {
            while index < route.points.count - 1, route.cumulativeDistances[index + 1] < meters { index += 1 }
            let p = route.points[index]
            let fix = TrackPoint(timestamp: startTime.addingTimeInterval(meters / 3), latitude: p.latitude, longitude: p.longitude, altitude: p.elevation ?? 0)
            fixes.append(fix)
            _ = guide.update(with: fix)
            meters += 10
        }
        return (guide, fixes)
    }
}
