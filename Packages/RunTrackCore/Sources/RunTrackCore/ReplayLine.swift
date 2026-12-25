import Foundation

/// The course of a replay as seen by a tilted camera. The 3D replay draws its line itself, on top
/// of the map, because the map's own lines lie on the ground, under its 3D trees and buildings.
public struct ReplayLine: Sendable {
    public struct Vertex: Equatable, Sendable {
        public var position: GeoPoint
        /// How much of the run lies behind this point, 0 to 1.
        public var fraction: Double
    }

    /// Where the camera is: `distance` meters from `center`, tilted `pitch` degrees from straight down.
    public struct Camera: Equatable, Sendable {
        public var center: GeoPoint
        public var distance: Double
        public var pitch: Double
        public var heading: Double

        public init(center: GeoPoint, distance: Double, pitch: Double, heading: Double) {
            self.center = center
            self.distance = distance
            self.pitch = pitch
            self.heading = heading
        }
    }

    public let vertices: [Vertex]

    /// - Parameter spacing: GPS fixes closer together than this, in meters, add nothing to see.
    public init(profile: TrackProfile, spacing: Double = 8) {
        var vertices: [Vertex] = []
        var last = -Double.infinity
        let total = max(profile.distanceMeters, 1)
        for i in profile.points.indices where profile.distances[i] - last >= spacing || i == profile.points.count - 1 {
            vertices.append(Vertex(position: profile.points[i], fraction: profile.distances[i] / total))
            last = profile.distances[i]
        }
        self.vertices = vertices
    }

    /// The parts in front of the camera, in running order. A point behind the camera has no place
    /// on the screen, so the line is cut there. Far away, only some of the points are kept.
    public func parts(seenBy camera: Camera) -> [[Vertex]] {
        let step = max(1, vertices.count / 300)
        let tilt = sin(camera.pitch * .pi / 180)
        let heading = camera.heading * .pi / 180
        let metersPerDegree = 111_195.0
        let shrink = cos(camera.center.latitude * .pi / 180)
        var parts: [[Vertex]] = [], current: [Vertex] = []
        for (i, vertex) in vertices.enumerated() {
            let north = (vertex.position.latitude - camera.center.latitude) * metersPerDegree
            let east = (vertex.position.longitude - camera.center.longitude) * metersPerDegree * shrink
            let ahead = east * sin(heading) + north * cos(heading)
            // Distance from the camera, measured along the direction it looks.
            let depth = camera.distance + ahead * tilt
            guard depth > camera.distance * 0.15 else {
                if !current.isEmpty { parts.append(current); current = [] }
                continue
            }
            let isNear = north * north + east * east < camera.distance * camera.distance * 1.5
            if isNear || i % step == 0 || i == vertices.count - 1 { current.append(vertex) }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }
}
