import Foundation

/// How well a route suits a planned session: a score out of 100, and what speaks for and
/// against it, so the runner can choose between several routes.
public struct RouteFit: Equatable, Sendable {
    public var score: Int
    public var pros: [String]
    public var cons: [String]

    /// "Great fit", "Good fit", "Fair fit" or "Poor fit".
    public var label: String {
        switch score {
        case 85...: return L10n.tr("Great fit")
        case 70..<85: return L10n.tr("Good fit")
        case 50..<70: return L10n.tr("Fair fit")
        default: return L10n.tr("Poor fit")
        }
    }

    /// The terrain to ask the route planner for.
    public static func terrain(for kind: SessionKind) -> Terrain {
        switch kind {
        case .tempo, .threshold, .intervals, .racePace, .progression, .race, .strides: return .flat
        case .long: return .rolling
        case .easy, .shakeout: return .any
        }
    }

    public static func evaluate(_ route: Route, for session: PlannedSession) -> RouteFit {
        var score = 100.0
        var pros: [String] = []
        var cons: [String] = []
        let planned = session.distanceKm * 1000
        let length = route.distanceMeters
        let km = { (meters: Double) in String(format: "%.1f", locale: Locale.current, meters / 1000) }

        // Length: the session should fit on the route without much running around at the end.
        if planned > 0, length > 0 {
            let ratio = length / planned
            if abs(ratio - 1) <= 0.05 {
                pros.append(L10n.tr("Matches the session length (%@ km).", km(length)))
            } else if ratio < 1 {
                let missing = planned - length
                score -= min(45, (1 - ratio) * 120)
                if route.isLoop && ratio >= 0.4 && ratio <= 0.55 {
                    pros.append(L10n.tr("Run the loop twice for the full session."))
                    score += 15
                } else {
                    cons.append(L10n.tr("%@ km short: add %@ km before or after.", km(missing), km(missing)))
                }
            } else {
                score -= min(45, (ratio - 1) * 100)
                cons.append(L10n.tr("%@ km longer than the session; you can stop early.", km(length - planned)))
            }
        }

        // Hills: fast sessions want flat ground, long runs like a little up and down.
        let climb = route.climbPerKilometer
        let quality = session.kind.isQuality || session.kind == .race || session.kind == .strides
        if route.hasElevation {
            if quality {
                if climb < 5 {
                    pros.append(L10n.tr("Flat, so the target paces are easy to hold."))
                } else {
                    score -= min(30, (climb - 5) * 2)
                    cons.append(L10n.tr("%@ m of climbing makes steady fast paces hard.", "\(Int(route.ascentMeters))"))
                }
            } else if session.kind == .long {
                if climb >= 4 && climb <= 15 {
                    pros.append(L10n.tr("Gentle hills build strength on a long run."))
                } else if climb > 20 {
                    score -= min(20, (climb - 20))
                    cons.append(L10n.tr("Hilly (%@ m up): run by effort, paces will be slower.", "\(Int(route.ascentMeters))"))
                }
            } else if climb > 20 {
                score -= min(15, (climb - 20) / 2)
                cons.append(L10n.tr("Hilly (%@ m up): keep the effort easy on the climbs.", "\(Int(route.ascentMeters))"))
            }
        } else {
            cons.append(L10n.tr("No height data, so hills are unknown."))
            score -= 5
        }

        // Turns: fast repeats need stretches without corners.
        let turnsPerKm = length > 0 ? Double(route.turns.count) / (length / 1000) : 0
        if quality {
            let longest = longestStraight(of: route)
            let rep = session.steps.filter { $0.kind == .run }.compactMap(\.meters).max() ?? 0
            if rep > 0, longest >= rep {
                pros.append(L10n.tr("A %@ km stretch without turns fits your repeats.", km(longest)))
            } else if turnsPerKm > 4 {
                score -= min(15, (turnsPerKm - 4) * 3)
                cons.append(L10n.tr("Many turns (%@), which break up fast running.", "\(route.turns.count)"))
            }
        } else if turnsPerKm <= 2 && length > 0 {
            pros.append(L10n.tr("Few turns, easy to follow."))
        }

        // Back where you started is handy, especially without a phone.
        if route.isLoop {
            pros.append(L10n.tr("Ends where it starts."))
        } else {
            score -= 5
            cons.append(L10n.tr("Ends away from the start."))
        }

        return RouteFit(score: Int(min(100, max(0, score)).rounded()), pros: pros, cons: cons)
    }

    /// The longest distance between two turns, in meters.
    static func longestStraight(of route: Route) -> Double {
        guard !route.cumulativeDistances.isEmpty else { return 0 }
        let marks = [0] + route.turns.map { route.cumulativeDistances[min(max(0, $0.pointIndex), max(0, route.cumulativeDistances.count - 1))] } + [route.distanceMeters]
        let sorted = marks.sorted()
        return zip(sorted, sorted.dropFirst()).map { $1 - $0 }.max() ?? 0
    }

    /// Routes in order of fit, best first.
    public static func ranked(_ routes: [Route], for session: PlannedSession) -> [(route: Route, fit: RouteFit)] {
        routes.map { ($0, evaluate($0, for: session)) }.sorted { $0.fit.score > $1.fit.score }
    }
}
