import Foundation

/// How the map on the Watch is framed during a run: the runner low on the screen, the way they
/// are running up, and the stretch to the next corner filling the space above.
public struct MapFraming: Equatable, Sendable {
    /// The middle of the map.
    public var center: GeoPoint
    /// Meters from the bottom to the top of the map.
    public var heightMeters: Double

    /// The longest stretch ahead that is shown, when the next corner is farther away.
    public static let longestStretch = 200.0
    /// The shortest, so the map does not zoom in on the runner's feet at a corner.
    public static let shortestStretch = 60.0
    /// Where on the screen the runner and the end of the stretch sit, from the top (0...1).
    /// The numbers above and below leave about this band free.
    static let runnerFromTop = 0.79
    static let stretchEndFromTop = 0.42
    /// MapKit puts the map's center in the middle of the part below the clock, not of the screen.
    static let centerFromTop = 0.61

    public init(runner: GeoPoint, course: Double, guidance: GuidanceStatus?) {
        let stretch = Self.stretch(for: guidance, from: runner)
        heightMeters = stretch / (Self.runnerFromTop - Self.stretchEndFromTop)
        center = runner.moved(meters: heightMeters * (Self.runnerFromTop - Self.centerFromTop), bearing: course)
    }

    /// Meters ahead that must be visible.
    static func stretch(for guidance: GuidanceStatus?, from runner: GeoPoint) -> Double {
        guard let guidance, !guidance.isFinished else { return longestStretch }
        var wanted: Double
        if guidance.isOffRoute || guidance.isApproaching {
            // Show the way back to the route, which can be farther than a corner.
            return guidance.target.map { min(400, max(shortestStretch, runner.distance(to: $0) * 1.15)) } ?? longestStretch
        }
        wanted = guidance.metersToNextTurn ?? guidance.remainingMeters
        // Two turns in quick succession are shown together.
        if let following = guidance.metersToFollowingTurn, following - wanted <= 40 { wanted = following }
        return min(longestStretch, max(shortestStretch, wanted * 1.05))
    }

    /// The camera distance at which MapKit shows `heightMeters` from bottom to top, looking straight
    /// down. MapKit's camera sees 30 degrees from bottom to top.
    public var cameraDistance: Double { heightMeters / (2 * tan(15 * Double.pi / 180)) }
}
