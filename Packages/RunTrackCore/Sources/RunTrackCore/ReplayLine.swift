import Foundation

/// The course of a replay as seen by a tilted camera. The 3D replay draws its line itself, on top
/// of the map, because the map's own lines lie on the ground, under its 3D trees and buildings.
public struct ReplayLine: Sendable {
    public struct Vertex: Equatable, Sendable {
        public var position: GeoPoint
        /// How much of the run lies behind this point, 0 to 1.
        public var fraction: Double
        /// The recorded height, in meters.
        public var elevation: Double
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

        private static let metersPerDegree = 111_195.0

        /// Meters above the level the camera looks at.
        private var eyeHeight: Double { distance * cos(pitch * .pi / 180) }

        /// Meters north and east of the point right below the camera.
        private func offset(of point: GeoPoint) -> (north: Double, east: Double) {
            let back = distance * sin(pitch * .pi / 180), angle = heading * .pi / 180
            return ((point.latitude - center.latitude) * Self.metersPerDegree + back * cos(angle),
                    (point.longitude - center.longitude) * Self.metersPerDegree * cos(center.latitude * .pi / 180) + back * sin(angle))
        }

        /// Whether something this high can be placed: not when it reaches up to the camera.
        public func canPlace(height: Double) -> Bool { height < eyeHeight * 0.8 }

        /// Where on level ground something `height` meters above `point` appears to be. The map
        /// only knows how to place level ground on the screen, and hills are not level.
        public func levelPoint(for point: GeoPoint, height: Double) -> GeoPoint {
            guard eyeHeight > 0 else { return point }
            // Never closer to the camera than a fifth of the way, or it would be off to infinity.
            let stretch = eyeHeight / (eyeHeight - min(height, eyeHeight * 0.8)) - 1
            let (north, east) = offset(of: point)
            return GeoPoint(latitude: point.latitude + north * stretch / Self.metersPerDegree,
                            longitude: point.longitude + east * stretch / (Self.metersPerDegree * cos(center.latitude * .pi / 180)))
        }

        /// The other way round: how high above `point` something is that the screen shows at
        /// `seen`. Tries heights until one lands there.
        /// - Parameters:
        ///   - guess: a likely height, to start from.
        ///   - project: where the map puts level ground on the screen.
        public func height(of point: GeoPoint, seenAt seen: (x: Double, y: Double), guess: Double = 0,
                           project: (GeoPoint) -> (x: Double, y: Double)) -> Double? {
            guard eyeHeight > 0 else { return nil }
            func miss(_ height: Double) -> (x: Double, y: Double) {
                let place = project(levelPoint(for: point, height: height))
                return (place.x - seen.x, place.y - seen.y)
            }
            var height = guess, error = miss(guess)
            var other = guess + eyeHeight * 0.05
            for _ in 0..<8 {
                if error.x * error.x + error.y * error.y < 0.25 { return height }
                // How the place on the screen moves with the height, and the step that gets closest.
                let shifted = miss(other), step = other - height
                let dx = (shifted.x - error.x) / step, dy = (shifted.y - error.y) / step
                let speed = dx * dx + dy * dy
                guard speed > 1e-9 else { return nil }
                let change = -(error.x * dx + error.y * dy) / speed
                guard change.isFinite, abs(change) > 0.01 else { break }
                height = min(eyeHeight * 0.7, max(-eyeHeight * 3, height + change))
                error = miss(height)
                other = height + max(1, abs(change) * 0.1)
            }
            // Close is good enough: the marker may be a frame behind.
            return error.x * error.x + error.y * error.y < 64 ? height : nil
        }
    }

    public let vertices: [Vertex]

    /// - Parameter spacing: GPS fixes closer together than this, in meters, add nothing to see.
    public init(profile: TrackProfile, spacing: Double = 8) {
        var vertices: [Vertex] = []
        var last = -Double.infinity
        let total = max(profile.distanceMeters, 1)
        for i in profile.points.indices where profile.distances[i] - last >= spacing || i == profile.points.count - 1 {
            vertices.append(Vertex(position: profile.points[i], fraction: profile.distances[i] / total, elevation: profile.elevations[i]))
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

/// How high the map's ground is along a run. The run's own heights give the shape of the hills;
/// where the map puts a few markers shows how far the map is off from them.
///
/// The map measures from a level of its own that it moves around, so what was seen at different
/// times is lined up first. And its hills only take shape while they load, so a marker that has
/// been out of sight for a while is forgotten: the markers in sight know better.
public struct ReplayGround: Sendable {
    private struct Sight: Sendable {
        /// Map height minus recorded height.
        var offset: Double
        var round: Int
    }

    /// Where the markers go.
    public let markers: [ReplayLine.Vertex]
    private var sights: [Sight?]
    /// The map's current level.
    private var level = 0.0
    private var round = 0
    private static let memory = 30
    /// What most markers in sight say the map is off by.
    private var usual = 0.0
    /// How far single markers may be from that, in meters. While the hills load, some markers
    /// stand on ground that is far too high or low. Those are left out, or the line would jump to them.
    private let leeway: Double

    public init(line: ReplayLine, count: Int = 200, meters: Double) {
        let spacing = max(50 / max(meters, 1), 1 / Double(count))
        var markers: [ReplayLine.Vertex] = []
        for vertex in line.vertices where markers.isEmpty || vertex.fraction - markers[markers.count - 1].fraction >= spacing || vertex.fraction == 1 {
            markers.append(vertex)
        }
        self.markers = markers
        sights = markers.map { _ in nil }
        // A run without recorded heights has only the markers to go by.
        let heights = markers.map(\.elevation)
        leeway = (heights.max() ?? 0) - (heights.min() ?? 0) > 1 ? 15 : .infinity
    }

    /// - Parameters:
    ///   - seen: heights of the markers in sight, above the map's current level.
    ///   - weight: how much to trust them, 0 to 1. Low while everything moves.
    public mutating func learn(_ seen: [Int: Double], weight: Double) {
        guard !seen.isEmpty else { return }
        round += 1
        for i in sights.indices {
            if let sight = sights[i], round - sight.round > Self.memory { sights[i] = nil }
        }
        let shifts = seen.compactMap { i, height in sights[i].map { $0.offset + markers[i].elevation - height } }.sorted()
        if !shifts.isEmpty { level = shifts[shifts.count / 2] }
        for (i, height) in seen {
            let now = height + level - markers[i].elevation
            sights[i] = Sight(offset: sights[i].map { $0.offset + (now - $0.offset) * weight } ?? now, round: round)
        }
        let offsets = sights.compactMap { $0?.offset }.sorted()
        usual = offsets[offsets.count / 2]
    }

    /// Height above the map's current level at a share of the run where `elevation` was recorded.
    public func height(at fraction: Double, elevation: Double) -> Double {
        var low = 0, high = markers.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if markers[mid].fraction <= fraction { low = mid } else { high = mid - 1 }
        }
        let before = stride(from: low, through: 0, by: -1).first { trusts($0) }
        let after = (min(low + 1, markers.count)..<markers.count).first { trusts($0) }
        let offset: Double
        switch (before.flatMap { sights[$0]?.offset }, after.flatMap { sights[$0]?.offset }) {
        case let (b?, a?):
            let from = markers[before ?? 0].fraction, to = markers[after ?? 0].fraction
            offset = b + (a - b) * (to > from ? min(1, max(0, (fraction - from) / (to - from))) : 0)
        case let (b?, nil): offset = b
        case let (nil, a?): offset = a
        case (nil, nil): return 0
        }
        return elevation + offset - level
    }

    /// Whether a marker is in sight and about as far off as most others.
    private func trusts(_ marker: Int) -> Bool {
        sights[marker].map { abs($0.offset - usual) <= leeway } ?? false
    }
}
