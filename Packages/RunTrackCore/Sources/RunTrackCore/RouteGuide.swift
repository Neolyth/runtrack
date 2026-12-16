import Foundation

/// Something the runner should hear (and, on the Watch, feel) while following a route.
public enum GuidanceCue: Equatable, Sendable {
    /// Guidance has started. `metersToStart` is set when the runner is away from the route.
    case started(routeMeters: Double, metersToStart: Double?)
    /// A turn coming up in about `meters`. `then` is a turn that follows right after it.
    case upcoming(RouteManeuver, meters: Int, then: TurnKind?)
    /// Turn here.
    case now(RouteManeuver, then: TurnKind?)
    /// The runner has left the route. `side` says where the route is, seen from the runner.
    case offRoute(side: Side?)
    case backOnRoute
    case wrongWay
    /// A whole kilometer of the route is done.
    case kilometer(done: Int, remainingMeters: Double)
    case finished

    public enum Side: String, Sendable { case left, right, ahead, behind }

    /// The sentence to speak, in the app's language.
    public var spokenText: String { spokenText(in: .current) }

    public func spokenText(in language: AppLanguage) -> String {
        switch language {
        case .english: return englishText
        case .german: return germanText
        }
    }

    private var englishText: String {
        switch self {
        case let .started(routeMeters, metersToStart):
            let length = "Route guidance on. \(Self.kilometersPhrase(routeMeters))."
            if let metersToStart, metersToStart > 40 {
                return length + " The route starts \(Self.metersPhrase(Self.rounded(metersToStart))) away."
            }
            return length
        case let .upcoming(m, meters, then):
            return "In \(Self.metersPhrase(meters)), \(Self.instruction(m))" + Self.thenPhrase(then) + "."
        case let .now(m, then):
            return Self.capitalized(Self.instruction(m)) + (m.kind == .roundabout ? "" : " now") + Self.thenPhrase(then) + "."
        case let .offRoute(side):
            switch side {
            case .left?: return "You're off the route. It's to your left."
            case .right?: return "You're off the route. It's to your right."
            case .behind?: return "You're off the route. It's behind you."
            case .ahead?, nil: return "You're off the route."
            }
        case .backOnRoute:
            return "Back on the route."
        case .wrongWay:
            return "Wrong way. Turn around."
        case let .kilometer(done, remainingMeters):
            let doneText = done == 1 ? "1 kilometer done" : "\(done) kilometers done"
            return remainingMeters >= 100 ? "\(doneText). \(Self.kilometersPhrase(remainingMeters)) to go." : "\(doneText)."
        case .finished:
            return "Route complete. Nice work!"
        }
    }

    /// Instruction for a maneuver, like "turn left onto Park Lane".
    public static func instruction(_ m: RouteManeuver) -> String {
        let street = m.street.map { " onto \($0)" } ?? ""
        switch m.kind {
        case .roundabout:
            if let exit = m.exitNumber { return "at the roundabout, take the \(ordinal(exit)) exit" + street }
            return "go through the roundabout" + street
        case .straight: return "continue straight" + street
        case .uTurn: return "turn around"
        case .arrive: return "you reach the finish"
        case .depart: return "start" + street
        case .slightLeft: return "bear left" + street
        case .slightRight: return "bear right" + street
        default: return m.kind.englishTitle.lowercased() + street
        }
    }

    private static func thenPhrase(_ then: TurnKind?) -> String {
        guard let then, then.isTurn else { return "" }
        switch then {
        case .left, .sharpLeft, .slightLeft, .keepLeft: return ", then left"
        case .right, .sharpRight, .slightRight, .keepRight: return ", then right"
        default: return ", then " + then.englishTitle.lowercased()
        }
    }

    static func ordinal(_ n: Int) -> String {
        switch n {
        case 1: return "first"
        case 2: return "second"
        case 3: return "third"
        case 4: return "fourth"
        case 5: return "fifth"
        default: return "\(n)th"
        }
    }

    /// Rounds a distance to something easy to say: 10 m steps below 100, 50 m below 1 km.
    public static func rounded(_ meters: Double) -> Int {
        if meters < 100 { return max(10, Int((meters / 10).rounded()) * 10) }
        return Int((meters / 50).rounded()) * 50
    }

    static func metersPhrase(_ meters: Int) -> String {
        if meters >= 1000 { return kilometersPhrase(Double(meters)) }
        return "\(meters) meters"
    }

    static func kilometersPhrase(_ meters: Double) -> String {
        let km = meters / 1000
        if abs(km - 1) < 0.05 { return "1 kilometer" }
        return "\(spokenNumber(km)) kilometers"
    }

    /// "5.2" or "12"; with a decimal comma in German ("5,2").
    private static func spokenNumber(_ km: Double, decimalMark: String = ".") -> String {
        let text = km < 10 ? String(format: "%.1f", km) : String(format: "%.0f", km)
        let trimmed = text.hasSuffix(".0") ? String(text.dropLast(2)) : text
        return trimmed.replacingOccurrences(of: ".", with: decimalMark)
    }

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    // MARK: German

    /// Short, informal sentences, like a running buddy: "In 200 Metern links abbiegen auf Parkstraße."
    private var germanText: String {
        typealias G = GuidanceCue
        switch self {
        case let .started(routeMeters, metersToStart):
            let length = "Navigation an. \(G.germanKilometers(routeMeters, dative: false))."
            if let metersToStart, metersToStart > 40 {
                return length + " Die Strecke beginnt in \(G.germanMeters(G.rounded(metersToStart), dative: true))."
            }
            return length
        case let .upcoming(m, meters, then):
            return "In \(G.germanMeters(meters, dative: true)) \(G.germanInstruction(m))" + G.germanThen(then) + "."
        case let .now(m, then):
            if m.kind == .roundabout { return G.capitalized(G.germanInstruction(m)) + G.germanThen(then) + "." }
            return "Jetzt \(G.germanInstruction(m))" + G.germanThen(then) + "."
        case let .offRoute(side):
            switch side {
            case .left?: return "Du bist von der Strecke abgekommen. Sie liegt links von dir."
            case .right?: return "Du bist von der Strecke abgekommen. Sie liegt rechts von dir."
            case .behind?: return "Du bist von der Strecke abgekommen. Sie liegt hinter dir."
            case .ahead?, nil: return "Du bist von der Strecke abgekommen."
            }
        case .backOnRoute:
            return "Wieder auf der Strecke."
        case .wrongWay:
            return "Falsche Richtung. Bitte umdrehen."
        case let .kilometer(done, remainingMeters):
            let doneText = done == 1 ? "1 Kilometer geschafft" : "\(done) Kilometer geschafft"
            return remainingMeters >= 100 ? "\(doneText). Noch \(G.germanKilometers(remainingMeters, dative: false))." : "\(doneText)."
        case .finished:
            return "Strecke geschafft. Stark gelaufen!"
        }
    }

    /// "links abbiegen auf Parkstraße", in the infinitive style of German navigation.
    static func germanInstruction(_ m: RouteManeuver) -> String {
        let street = m.street.map { " auf \($0)" } ?? ""
        switch m.kind {
        case .roundabout:
            if let exit = m.exitNumber { return "im Kreisverkehr die \(germanOrdinal(exit)) Ausfahrt nehmen" + street }
            return "durch den Kreisverkehr" + street
        case .straight: return "geradeaus weiter" + street
        case .uTurn: return "umdrehen"
        case .arrive: return "bist du am Ziel"
        case .depart: return "los" + street
        case .left: return "links abbiegen" + street
        case .right: return "rechts abbiegen" + street
        case .sharpLeft: return "scharf links abbiegen" + street
        case .sharpRight: return "scharf rechts abbiegen" + street
        case .slightLeft: return "leicht links halten" + street
        case .slightRight: return "leicht rechts halten" + street
        case .keepLeft: return "links halten" + street
        case .keepRight: return "rechts halten" + street
        }
    }

    private static func germanThen(_ then: TurnKind?) -> String {
        guard let then, then.isTurn else { return "" }
        switch then {
        case .left, .sharpLeft, .slightLeft, .keepLeft: return ", dann links"
        case .right, .sharpRight, .slightRight, .keepRight: return ", dann rechts"
        case .straight: return ", dann geradeaus"
        case .uTurn: return ", dann umdrehen"
        case .roundabout: return ", dann in den Kreisverkehr"
        default: return ""
        }
    }

    static func germanOrdinal(_ n: Int) -> String {
        switch n {
        case 1: return "erste"
        case 2: return "zweite"
        case 3: return "dritte"
        case 4: return "vierte"
        case 5: return "fünfte"
        default: return "\(n)."
        }
    }

    /// "200 Meter", or "200 Metern" after "in".
    static func germanMeters(_ meters: Int, dative: Bool) -> String {
        if meters >= 1000 { return germanKilometers(Double(meters), dative: dative) }
        return "\(meters) \(dative ? "Metern" : "Meter")"
    }

    /// "5,2 Kilometer", or "5,2 Kilometern" after "in"; "einem Kilometer" for one.
    static func germanKilometers(_ meters: Double, dative: Bool) -> String {
        let km = meters / 1000
        if abs(km - 1) < 0.05 { return dative ? "einem Kilometer" : "1 Kilometer" }
        return "\(spokenNumber(km, decimalMark: ",")) \(dative ? "Kilometern" : "Kilometer")"
    }
}

/// Where the runner is on the route, for the screen.
public struct GuidanceStatus: Equatable, Sendable {
    /// Meters of the route covered so far.
    public var progressMeters: Double
    public var remainingMeters: Double
    public var nextTurn: RouteManeuver?
    public var metersToNextTurn: Double?
    public var isOffRoute: Bool
    /// Meters between the runner and the route.
    public var metersFromRoute: Double
    /// Before the runner has reached the route the first time.
    public var isApproaching: Bool
    public var isFinished: Bool

    /// Big text for the navigation panel, like "Turn left".
    public var headline: String {
        if isFinished { return L10n.tr("Route complete") }
        if isApproaching { return L10n.tr("Head to the start") }
        if isOffRoute { return L10n.tr("Off route") }
        return nextTurn?.kind.title ?? L10n.tr("Follow the route")
    }

    public var symbolName: String {
        if isFinished { return "flag.checkered" }
        if isOffRoute || isApproaching { return "location.north.line.fill" }
        return nextTurn?.kind.symbolName ?? "arrow.up"
    }
}

/// Follows the runner along a planned route and decides what to tell them.
///
/// Feed it every GPS fix with `update(with:)`. Like `RunTracker` it owns no clock and no
/// hardware, so it behaves the same in tests as on a device.
public struct RouteGuide: Sendable {
    public let route: Route

    /// Farther than this from the route counts as off route.
    public var offRouteMeters: Double = 35
    /// Closer than this counts as back on the route.
    public var backOnRouteMeters: Double = 20
    /// The early warning before a turn comes at about this distance.
    public var earlyWarningMeters: Double = 200
    /// "Turn now" comes at about this distance.
    public var turnNowMeters: Double = 30
    /// Say each finished kilometer of the route.
    public var announcesKilometers = true

    public private(set) var status: GuidanceStatus
    private let xy: [LocalPlane.XY]
    private let origin: GeoPoint
    private var matched = false
    private var startedCueSent = false
    private var farFixes = 0
    private var lastOffRouteCue: Date?
    private var lastWrongWayCue: Date?
    private var backwardMeters = 0.0
    private var lastXY: LocalPlane.XY?
    private var announcedEarly: Set<Int> = []
    private var announcedNow: Set<Int> = []
    private var kilometersAnnounced = 0
    private let turns: [RouteManeuver]

    public init(route: Route) {
        self.route = route
        origin = route.points.first?.geoPoint ?? GeoPoint(latitude: 0, longitude: 0)
        xy = route.points.map { LocalPlane.project($0.geoPoint, origin: route.points.first?.geoPoint ?? GeoPoint(latitude: 0, longitude: 0)) }
        turns = route.turns
        status = GuidanceStatus(progressMeters: 0, remainingMeters: route.distanceMeters, nextTurn: route.turns.first,
                                metersToNextTurn: route.turns.first.map { route.distance(of: $0) },
                                isOffRoute: false, metersFromRoute: 0, isApproaching: true, isFinished: false)
    }

    /// Takes in a GPS fix and returns what to say, usually nothing.
    public mutating func update(with fix: TrackPoint) -> [GuidanceCue] {
        guard route.points.count > 1, !status.isFinished else { return [] }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 40 else { return [] }
        let here = LocalPlane.project(fix.geoPoint, origin: origin)
        var cues: [GuidanceCue] = []
        let previousXY = lastXY
        if previousXY.map({ hypot(here.x - $0.x, here.y - $0.y) >= 3 }) ?? true { lastXY = here }

        if !matched {
            // Not yet on the route: the runner may be walking to its start.
            let nearest = closest(to: here, from: 0, to: route.distanceMeters, preferNear: 0)
            if !startedCueSent {
                startedCueSent = true
                let toStart = fix.geoPoint.distance(to: route.points[0].geoPoint)
                cues.append(.started(routeMeters: route.distanceMeters, metersToStart: nearest.distance > offRouteMeters ? toStart : nil))
            }
            status.metersFromRoute = nearest.distance
            guard nearest.distance <= backOnRouteMeters + 5 else { return cues }
            matched = true
            status.isApproaching = false
            setProgress(nearest.along)
            kilometersAnnounced = Int(status.progressMeters / 1000)
            return cues + turnCues()
        }

        let previous = status.progressMeters
        // Normally search just behind and ahead of where the runner was, so a loop's finish
        // is not mistaken for its start, and crossing paths do not make the runner jump.
        var match = closest(to: here, from: previous - 60, to: previous + 250, preferNear: previous)
        if status.isOffRoute {
            let anywhere = closest(to: here, from: 0, to: route.distanceMeters, preferNear: previous)
            if anywhere.distance < match.distance - 10 { match = anywhere }
        }
        status.metersFromRoute = match.distance

        if status.isOffRoute {
            if match.distance <= backOnRouteMeters {
                status.isOffRoute = false
                farFixes = 0
                setProgress(match.along)
                cues.append(.backOnRoute)
                cues += turnCues()
            } else if let last = lastOffRouteCue, fix.timestamp.timeIntervalSince(last) >= 60 {
                lastOffRouteCue = fix.timestamp
                cues.append(.offRoute(side: side(of: match.point, from: here, previous: previousXY)))
            }
            return cues
        }

        if match.distance > offRouteMeters {
            farFixes += 1
            if farFixes >= 2 {
                status.isOffRoute = true
                lastOffRouteCue = fix.timestamp
                cues.append(.offRoute(side: side(of: match.point, from: here, previous: previousXY)))
            }
            return cues
        }
        farFixes = 0

        // Running the route backwards?
        if match.along < previous - 1 {
            backwardMeters += previous - match.along
        } else if match.along > previous + 5 {
            backwardMeters = 0
        }
        if backwardMeters > 40 {
            backwardMeters = 0
            if lastWrongWayCue.map({ fix.timestamp.timeIntervalSince($0) >= 60 }) ?? true {
                lastWrongWayCue = fix.timestamp
                cues.append(.wrongWay)
            }
        }

        setProgress(match.along)
        cues += turnCues()

        if announcesKilometers {
            let done = Int(status.progressMeters / 1000)
            if done > kilometersAnnounced, status.remainingMeters > 150 {
                kilometersAnnounced = done
                cues.append(.kilometer(done: done, remainingMeters: status.remainingMeters))
            }
        }
        if status.remainingMeters <= 25 {
            status.isFinished = true
            status.nextTurn = nil
            status.metersToNextTurn = nil
            cues.append(.finished)
        }
        return cues
    }

    private mutating func setProgress(_ along: Double) {
        status.progressMeters = max(0, min(route.distanceMeters, along))
        status.remainingMeters = max(0, route.distanceMeters - status.progressMeters)
        let next = turns.first { route.distance(of: $0) > status.progressMeters + 5 }
        status.nextTurn = next
        status.metersToNextTurn = next.map { route.distance(of: $0) - status.progressMeters }
    }

    /// Cues for the next turn, each said once.
    private mutating func turnCues() -> [GuidanceCue] {
        guard let next = status.nextTurn, let meters = status.metersToNextTurn,
              let index = turns.firstIndex(of: next) else { return [] }
        let nextDistance = route.distance(of: next)
        let following = index + 1 < turns.count ? turns[index + 1] : nil
        // A second turn soon after: mention it with this one.
        let then = following.flatMap { route.distance(of: $0) - nextDistance <= 60 ? $0.kind : nil }

        if meters <= turnNowMeters {
            guard !announcedNow.contains(index) else { return [] }
            announcedNow.insert(index)
            announcedEarly.insert(index)
            return [.now(next, then: then)]
        }
        if meters <= earlyWarningMeters + 20, !announcedEarly.contains(index) {
            announcedEarly.insert(index)
            // Skip the early warning when the previous turn was just before: it would only crowd the "now".
            let previousDistance = index > 0 ? route.distance(of: turns[index - 1]) : -Double.infinity
            guard meters > turnNowMeters + 50, nextDistance - previousDistance > 100 else { return [] }
            return [.upcoming(next, meters: GuidanceCue.rounded(meters), then: then)]
        }
        return []
    }

    /// The closest point of the route within a stretch of it. When two parts of the route
    /// are about equally close, the one nearer to `preferNear` meters wins.
    private func closest(to p: LocalPlane.XY, from low: Double, to high: Double, preferNear: Double) -> (distance: Double, along: Double, point: LocalPlane.XY) {
        let d = route.cumulativeDistances
        var best: (distance: Double, along: Double, point: LocalPlane.XY, score: Double)?
        for i in 0..<(xy.count - 1) {
            guard d[i + 1] >= low, d[i] <= high else { continue }
            let (distance, t) = LocalPlane.distance(from: p, toSegment: xy[i], xy[i + 1])
            let along = d[i] + (d[i + 1] - d[i]) * t
            // Each 100 m away from where the runner is expected counts like 10 m off.
            let score = distance + abs(along - preferNear) / 10
            if best == nil || score < best!.score {
                let point = LocalPlane.XY(x: xy[i].x + (xy[i + 1].x - xy[i].x) * t, y: xy[i].y + (xy[i + 1].y - xy[i].y) * t)
                best = (distance, along, point, score)
            }
        }
        guard let best else { return (Double.infinity, preferNear, p) }
        return (best.distance, best.along, best.point)
    }

    /// Where a point lies as seen by a runner heading from `previous` to `here`.
    private func side(of target: LocalPlane.XY, from here: LocalPlane.XY, previous: LocalPlane.XY?) -> GuidanceCue.Side? {
        guard let previous, hypot(here.x - previous.x, here.y - previous.y) >= 3 else { return nil }
        let heading = atan2(here.x - previous.x, here.y - previous.y) * 180 / .pi
        let toTarget = atan2(target.x - here.x, target.y - here.y) * 180 / .pi
        let change = Angle.difference(from: heading, to: toTarget)
        switch abs(change) {
        case ..<30: return .ahead
        case 135...: return .behind
        default: return change > 0 ? .right : .left
        }
    }
}
