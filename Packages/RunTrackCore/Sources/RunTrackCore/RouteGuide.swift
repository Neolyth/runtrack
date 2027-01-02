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
    /// Guidance found a way along the paths from here to the route, `meters` long.
    case approach(meters: Int)
    /// Where the route is, for a runner heading to it with no paths to follow.
    case routeDirection(side: Side, meters: Int)
    /// The runner kept off the route, so a new way was found that rejoins it in `rejoinMeters`.
    case rerouted(rejoinMeters: Int)
    /// The runner kept off the route and no new way was found: guidance is quiet until they are back.
    case freeRunning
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
        case let .approach(meters):
            return "I'll guide you to the route, \(Self.metersPhrase(meters)) from here."
        case let .routeDirection(side, meters):
            let place: String
            switch side {
            case .left: place = "to your left"
            case .right: place = "to your right"
            case .ahead: place = "ahead of you"
            case .behind: place = "behind you"
            }
            return "The route is \(Self.metersPhrase(meters)) \(place)."
        case let .rerouted(rejoinMeters):
            return "New way. You rejoin the route in \(Self.metersPhrase(rejoinMeters))."
        case .freeRunning:
            return "OK, your own way. I'll guide you again when you're back on the route."
        case let .kilometer(done, remainingMeters):
            let doneText = done == 1 ? "1 kilometer done" : "\(done) kilometers done"
            return remainingMeters >= 100 ? "\(doneText). \(Self.kilometersPhrase(remainingMeters)) to go." : "\(doneText)."
        case .finished:
            return "Route complete. Nice work!"
        }
    }

    /// Instruction for a maneuver, like "turn left onto Park Lane".
    public static func instruction(_ m: RouteManeuver) -> String {
        let street = m.street.map { " onto \($0)" } ?? englishWay(m.way)
        if m.atFork == true {
            switch m.kind {
            case .keepLeft: return "at the fork, keep left" + street
            case .keepRight: return "at the fork, keep right" + street
            default: return "take the middle way" + street
            }
        }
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

    private static func englishWay(_ way: WayKind?) -> String {
        switch way {
        case .footpath?: return " onto the footpath"
        case .steps?: return " onto the steps"
        case .road?, .driveway?, nil: return ""
        }
    }

    private static func germanWay(_ way: WayKind?) -> String {
        switch way {
        case .footpath?: return " auf den Fußweg"
        case .steps?: return " auf die Treppe"
        case .road?, .driveway?, nil: return ""
        }
    }

    private static func thenPhrase(_ then: TurnKind?) -> String {
        guard let then, then.isTurn else { return "" }
        switch then {
        case .sharpLeft: return ", then sharp left"
        case .sharpRight: return ", then sharp right"
        case .left, .slightLeft, .keepLeft: return ", then left"
        case .right, .slightRight, .keepRight: return ", then right"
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
        case let .approach(meters):
            return "Ich führe dich zur Strecke, \(G.germanMeters(meters, dative: false)) von hier."
        case let .routeDirection(side, meters):
            let place: String
            switch side {
            case .left: place = "links von dir"
            case .right: place = "rechts von dir"
            case .ahead: place = "vor dir"
            case .behind: place = "hinter dir"
            }
            return "Die Strecke liegt \(G.germanMeters(meters, dative: false)) \(place)."
        case let .rerouted(rejoinMeters):
            return "Neuer Weg. In \(G.germanMeters(rejoinMeters, dative: true)) bist du wieder auf der Strecke."
        case .freeRunning:
            return "Okay, dein eigener Weg. Ich melde mich wieder, wenn du zurück auf der Strecke bist."
        case let .kilometer(done, remainingMeters):
            let doneText = done == 1 ? "1 Kilometer geschafft" : "\(done) Kilometer geschafft"
            return remainingMeters >= 100 ? "\(doneText). Noch \(G.germanKilometers(remainingMeters, dative: false))." : "\(doneText)."
        case .finished:
            return "Strecke geschafft. Stark gelaufen!"
        }
    }

    /// "links abbiegen auf Parkstraße", in the infinitive style of German navigation.
    static func germanInstruction(_ m: RouteManeuver) -> String {
        let street = m.street.map { " auf \($0)" } ?? germanWay(m.way)
        if m.atFork == true {
            switch m.kind {
            case .keepLeft: return "an der Gabelung links halten" + street
            case .keepRight: return "an der Gabelung rechts halten" + street
            default: return "den mittleren Weg nehmen" + street
            }
        }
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
        case .sharpLeft: return ", dann scharf links"
        case .sharpRight: return ", dann scharf rechts"
        case .left, .slightLeft, .keepLeft: return ", dann links"
        case .right, .slightRight, .keepRight: return ", dann rechts"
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
    /// Meters to the turn after the next one.
    public var metersToFollowingTurn: Double?
    public var isOffRoute: Bool
    /// Meters between the runner and the route.
    public var metersFromRoute: Double
    /// Before the runner has reached the route the first time.
    public var isApproaching: Bool
    public var isFinished: Bool
    /// The runner chose their own way and guidance stays quiet until they are back on the route.
    public var isFreeRunning = false
    /// The point of the route to head for, while approaching it or off it.
    public var target: GeoPoint?
    /// Where that point is, in degrees from the way the runner is moving (positive to the right).
    /// Nil until the runner has moved a little.
    public var directionToTarget: Double?

    /// Big text for the navigation panel, like "Turn left".
    public var headline: String {
        if isFinished { return L10n.tr("Route complete") }
        if isApproaching { return L10n.tr("Head to the start") }
        if isFreeRunning { return L10n.tr("Your own way") }
        if isOffRoute { return L10n.tr("Off route") }
        return nextTurn?.kind.title ?? L10n.tr("Follow the route")
    }

    /// How far to turn the arrow, in degrees clockwise, so it points at the route while the
    /// runner is heading to it or off it.
    public var arrowRotation: Double {
        guard !isFinished, isOffRoute || isApproaching else { return 0 }
        return directionToTarget ?? 0
    }

    /// The runner's last position and the point of the route to head for, for a line on the map.
    public func lineToTarget(from here: GeoPoint?) -> [GeoPoint]? {
        guard !isFinished, isOffRoute || isApproaching, let here, let target else { return nil }
        return [here, target]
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
///
/// Guidance starts wherever the runner is: on the route it goes from there (a loop is turned
/// so it starts and ends there), and away from it the runner is led to it, along the paths when
/// a `PathNetwork` is known. A runner who stays off the route for a minute has chosen another
/// way: they get a new way back to the route, or, without paths, quiet until they are back.
public struct RouteGuide: Sendable {
    /// The route as planned.
    public let plannedRoute: Route
    /// The route being followed now: the planned one, possibly started elsewhere or with a new way back to it.
    public private(set) var route: Route
    /// Goes up each time `route` changes, so the map can redraw it.
    public private(set) var revision = 0
    /// The paths around the route, for ways to it without a network connection.
    public private(set) var network: PathNetwork?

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
    /// How long the runner may be off the route before guidance accepts their choice.
    public var acceptOffRouteAfter: TimeInterval = 60
    /// Or how far they may run off it.
    public var acceptOffRouteMeters: Double = 250

    public private(set) var status: GuidanceStatus
    private var xy: [LocalPlane.XY] = []
    private var origin = GeoPoint(latitude: 0, longitude: 0)
    private var turns: [RouteManeuver] = []
    private var matched = false
    private var startedCueSent = false
    private var approachTried = false
    private var farFixes = 0
    private var lastWrongWayCue: Date?
    private var backwardMeters = 0.0
    private var lastXY: LocalPlane.XY?
    private var lastMatchTime: Date?
    /// Turns already told, by their point on the route.
    private var announcedEarly: Set<Int> = []
    private var announcedNow: Set<Int> = []
    private var kilometersAnnounced = 0
    /// Meters of guidance before the current `route` began, so kilometers keep counting.
    private var metersBefore = 0.0
    // Heading, from a point some meters back.
    private var headingAnchor: GeoPoint?
    private var heading: Double?
    // Off the route.
    private var offRouteSince: Date?
    private var offRouteDistance = 0.0
    private var lastRerouteTry: Date?
    private var reroutesInARow = 0
    /// Where the last new way joins the current route, in meters along it.
    private var lastJoin = -Double.infinity
    // Heading to the route without paths.
    private var lastDirectionCue: Date?
    private var directionCues = 0

    public init(route: Route, network: PathNetwork? = nil) {
        let network = network.flatMap { $0.isEmpty ? nil : $0 }
        let route = TurnRefiner.refine(route, network: network)
        plannedRoute = route
        self.route = route
        self.network = network
        status = GuidanceStatus(progressMeters: 0, remainingMeters: route.distanceMeters, nextTurn: nil, metersToNextTurn: nil,
                                isOffRoute: false, metersFromRoute: 0, isApproaching: true, isFinished: false)
        setRoute(route)
        status.isApproaching = true
    }

    /// Adds the paths when they arrive after guidance has started.
    public mutating func attach(_ network: PathNetwork) {
        guard !network.isEmpty else { return }
        self.network = network
        // Now that the junctions are known, look at the turns again. The points stay the same.
        route = TurnRefiner.refine(route, network: network)
        turns = route.turns
        if matched, !status.isOffRoute, !status.isFinished { setProgress(status.progressMeters) }
    }

    private mutating func setRoute(_ new: Route) {
        let new = TurnRefiner.refine(new, network: network)
        route = new
        revision += 1
        origin = new.points.first?.geoPoint ?? GeoPoint(latitude: 0, longitude: 0)
        xy = new.points.map { LocalPlane.project($0.geoPoint, origin: origin) }
        turns = new.turns
        announcedEarly = []
        announcedNow = []
        lastXY = nil
        backwardMeters = 0
        setProgress(0)
        status.isOffRoute = false
        status.isFreeRunning = false
        status.isApproaching = false
        status.target = nil
        status.directionToTarget = nil
    }

    /// Takes in a GPS fix and returns what to say, usually nothing.
    public mutating func update(with fix: TrackPoint) -> [GuidanceCue] {
        guard route.points.count > 1, !status.isFinished else { return [] }
        guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 40 else { return [] }
        let geo = fix.geoPoint
        updateHeading(geo)
        let here = LocalPlane.project(geo, origin: origin)
        if lastXY.map({ hypot(here.x - $0.x, here.y - $0.y) >= 3 }) ?? true {
            if status.isOffRoute, let last = lastXY { offRouteDistance += hypot(here.x - last.x, here.y - last.y) }
            lastXY = here
        }
        if !matched { return begin(at: fix) }

        let previous = status.progressMeters
        // Search just behind and a little ahead of where the runner was, no farther than they can
        // have run since: a loop's finish is not mistaken for its start, and on a hairpin bend the
        // runner does not jump to the far side and miss the turn.
        let seconds = lastMatchTime.map { min(30, max(1, fix.timestamp.timeIntervalSince($0))) } ?? 5
        var match = closest(to: here, from: previous - 60, to: previous + 40 + 8 * seconds, preferNear: previous)
        if status.isOffRoute {
            let anywhere = closest(to: here, from: 0, to: route.distanceMeters, preferNear: previous)
            if anywhere.distance < match.distance - 10 { match = anywhere }
        }
        status.metersFromRoute = match.distance

        if status.isOffRoute {
            var cues: [GuidanceCue] = []
            if match.distance <= backOnRouteMeters {
                status.isOffRoute = false
                status.isFreeRunning = false
                status.target = nil
                status.directionToTarget = nil
                farFixes = 0
                offRouteSince = nil
                if match.along > lastJoin + 100 { reroutesInARow = 0 }
                lastMatchTime = fix.timestamp
                setProgress(match.along)
                cues.append(.backOnRoute)
                cues += turnCues()
            } else {
                point(at: match.point, from: geo)
                cues += acceptOwnWay(at: fix)
            }
            return cues
        }

        if match.distance > offRouteMeters {
            farFixes += 1
            if farFixes >= 2 {
                status.isOffRoute = true
                offRouteSince = fix.timestamp
                offRouteDistance = 0
                lastRerouteTry = nil
                point(at: match.point, from: geo)
                return [.offRoute(side: side(of: match.point, from: here))]
            }
            return []
        }
        farFixes = 0
        lastMatchTime = fix.timestamp
        if match.along > lastJoin + 100 { reroutesInARow = 0 }

        var cues: [GuidanceCue] = []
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
            let done = Int((metersBefore + status.progressMeters) / 1000)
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

    // MARK: Starting

    /// Before the runner is on the route: start from here, or lead them to it.
    private mutating func begin(at fix: TrackPoint) -> [GuidanceCue] {
        let geo = fix.geoPoint
        let here = LocalPlane.project(geo, origin: origin)
        var cues: [GuidanceCue] = []
        // A loop can start anywhere on it; another route preferably near its start.
        let nearest = closest(to: here, from: 0, to: route.distanceMeters, preferNear: 0, alongWeight: route.isLoop ? 0 : 0.1)
        status.metersFromRoute = nearest.distance
        let first = !startedCueSent
        startedCueSent = true

        if nearest.distance <= (first ? 30 : backOnRouteMeters + 5) {
            startOnRoute(at: nearest.along, time: fix.timestamp)
            if first { cues.append(.started(routeMeters: route.distanceMeters, metersToStart: nil)) }
            return cues + turnCues()
        }

        if !approachTried, let network {
            approachTried = true
            if let approach = approachRoute(from: geo, network: network) {
                let meters = approach.meters
                setRoute(approach.route)
                matched = true
                lastMatchTime = fix.timestamp
                cues.append(.started(routeMeters: route.distanceMeters, metersToStart: nil))
                cues.append(.approach(meters: GuidanceCue.rounded(meters)))
                return cues + turnCues()
            }
        }

        if first { cues.append(.started(routeMeters: plannedRoute.distanceMeters, metersToStart: nearest.distance)) }
        point(at: nearest.point, from: geo)
        // No paths to follow: say where the route is, now and then, while the runner heads there.
        if let direction = status.directionToTarget, directionCues < 3,
           lastDirectionCue.map({ fix.timestamp.timeIntervalSince($0) >= 60 }) ?? true {
            lastDirectionCue = fix.timestamp
            directionCues += 1
            cues.append(.routeDirection(side: Self.side(for: direction), meters: GuidanceCue.rounded(nearest.distance)))
        }
        return cues
    }

    /// Starts on the route at `along` meters. A loop is turned to start (and end) there.
    private mutating func startOnRoute(at along: Double, time: Date) {
        if route.isLoop, along > 30, along < route.distanceMeters - 30 {
            setRoute(route.rotated(toStartAt: along))
        } else {
            status.isApproaching = false
            setProgress(along)
        }
        status.isApproaching = false
        status.target = nil
        status.directionToTarget = nil
        matched = true
        lastMatchTime = time
        kilometersAnnounced = Int(status.progressMeters / 1000)
    }

    /// The route with a way to it in front: for a loop, joining it where the paths reach it
    /// soonest and coming back the same way at the end; for a route from A to B, joining it
    /// near its start.
    private func approachRoute(from here: GeoPoint, network: PathNetwork) -> (route: Route, meters: Double)? {
        let total = route.distanceMeters
        if route.isLoop {
            guard let way = network.detour(from: here, to: route, joinBetween: 0, and: total, maxMeters: 3000) else { return nil }
            let loop = route.rotated(toStartAt: way.joinAlong)
            let pieces = [Route.Piece(way.points), loop.piece(from: 0, to: loop.distanceMeters), Route.Piece(way.points.reversed())]
            return (Route.spliced(pieces, like: route, isLoop: true), way.meters)
        }
        guard let way = network.detour(from: here, to: route, joinBetween: 0, and: total, skipWeight: 1, maxMeters: 3000) else { return nil }
        return (Route.spliced([Route.Piece(way.points), route.piece(from: way.joinAlong, to: total)], like: route, isLoop: false), way.meters)
    }

    // MARK: Off the route

    /// After a minute off the route the runner has chosen another way: find a new way back to
    /// the route further on, or else stay quiet until they are back on it.
    private mutating func acceptOwnWay(at fix: TrackPoint) -> [GuidanceCue] {
        guard let since = offRouteSince else { return [] }
        let accepted = fix.timestamp.timeIntervalSince(since) >= acceptOffRouteAfter || offRouteDistance >= acceptOffRouteMeters
        guard accepted else { return [] }
        if status.isFreeRunning {
            // Try now and then for a way back, in case the runner has come near other paths.
            guard network != nil, reroutesInARow < 3,
                  lastRerouteTry.map({ fix.timestamp.timeIntervalSince($0) >= 120 }) ?? true else { return [] }
            lastRerouteTry = fix.timestamp
            return reroute(at: fix).map { [.rerouted(rejoinMeters: GuidanceCue.rounded($0))] } ?? []
        }
        lastRerouteTry = fix.timestamp
        if reroutesInARow < 3, let meters = reroute(at: fix) {
            return [.rerouted(rejoinMeters: GuidanceCue.rounded(meters))]
        }
        status.isFreeRunning = true
        return [.freeRunning]
    }

    /// Replaces the route by a way from here along the paths, joining the route at least
    /// 400 m on from where the runner left it (the stretch they avoided may be longer than it
    /// looks), and past where the last new way joined when they did not take that one either.
    /// Returns the meters to where it joins.
    private mutating func reroute(at fix: TrackPoint) -> Double? {
        guard let network else { return nil }
        let total = route.distanceMeters
        let left = status.progressMeters
        let low = min(max(left + 400, lastJoin + 200), total - 5)
        guard let way = network.detour(from: fix.geoPoint, heading: heading, to: route, joinBetween: low, and: total,
                                       skipWeight: 0.5, skipFrom: left, avoiding: left...max(left, low - 20),
                                       maxMeters: 4000) else { return nil }
        let new = Route.spliced([Route.Piece(way.points), route.piece(from: way.joinAlong, to: total)], like: route, isLoop: route.isLoop)
        guard new.points.count > 1 else { return nil }
        metersBefore += left + offRouteDistance
        setRoute(new)
        lastJoin = way.meters
        reroutesInARow += 1
        offRouteSince = nil
        farFixes = 0
        lastMatchTime = fix.timestamp
        kilometersAnnounced = Int(metersBefore / 1000)
        return way.meters
    }

    // MARK: Helpers

    private mutating func updateHeading(_ p: GeoPoint) {
        guard let anchor = headingAnchor else { headingAnchor = p; return }
        if anchor.distance(to: p) >= 8 {
            heading = anchor.bearing(to: p)
            headingAnchor = p
        }
    }

    /// Sets where the runner should head for, and its direction.
    private mutating func point(at target: LocalPlane.XY, from here: GeoPoint) {
        let goal = LocalPlane.unproject(target, origin: origin)
        status.target = goal
        status.directionToTarget = heading.map { Angle.difference(from: $0, to: here.bearing(to: goal)) }
    }

    private mutating func setProgress(_ along: Double) {
        status.progressMeters = max(0, min(route.distanceMeters, along))
        status.remainingMeters = max(0, route.distanceMeters - status.progressMeters)
        let ahead = turns.drop { route.distance(of: $0) <= status.progressMeters + 5 }
        let next = ahead.first
        status.nextTurn = next
        status.metersToFollowingTurn = ahead.dropFirst().first.map { route.distance(of: $0) - status.progressMeters }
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
            guard !announcedNow.contains(next.pointIndex) else { return [] }
            announcedNow.insert(next.pointIndex)
            announcedEarly.insert(next.pointIndex)
            return [.now(next, then: then)]
        }
        if meters <= earlyWarningMeters + 20, !announcedEarly.contains(next.pointIndex) {
            announcedEarly.insert(next.pointIndex)
            // Skip the early warning when the previous turn was just before: it would only crowd the "now".
            let previousDistance = index > 0 ? route.distance(of: turns[index - 1]) : -Double.infinity
            guard meters > turnNowMeters + 50, nextDistance - previousDistance > 100 else { return [] }
            return [.upcoming(next, meters: GuidanceCue.rounded(meters), then: then)]
        }
        return []
    }

    /// The closest point of the route within a stretch of it. When two parts of the route are
    /// about equally close, the one nearer to `preferNear` meters wins: each 100 m away from it
    /// counts like `alongWeight` × 100 m off.
    private func closest(to p: LocalPlane.XY, from low: Double, to high: Double, preferNear: Double,
                         alongWeight: Double = 0.25) -> (distance: Double, along: Double, point: LocalPlane.XY) {
        let d = route.cumulativeDistances
        var best: (distance: Double, along: Double, point: LocalPlane.XY, score: Double)?
        for i in 0..<(xy.count - 1) {
            guard d[i + 1] >= low, d[i] <= high else { continue }
            let (distance, t) = LocalPlane.distance(from: p, toSegment: xy[i], xy[i + 1])
            let along = min(max(d[i] + (d[i + 1] - d[i]) * t, low), high)
            let score = distance + abs(along - preferNear) * alongWeight
            if best == nil || score < best!.score {
                let point = LocalPlane.XY(x: xy[i].x + (xy[i + 1].x - xy[i].x) * t, y: xy[i].y + (xy[i + 1].y - xy[i].y) * t)
                best = (distance, along, point, score)
            }
        }
        guard let best else { return (Double.infinity, preferNear, p) }
        return (best.distance, best.along, best.point)
    }

    /// Where a point lies as seen by the runner, from the way they are moving.
    private func side(of target: LocalPlane.XY, from here: LocalPlane.XY) -> GuidanceCue.Side? {
        guard let heading else { return nil }
        let toTarget = atan2(target.x - here.x, target.y - here.y) * 180 / .pi
        return Self.side(for: Angle.difference(from: heading, to: toTarget))
    }

    static func side(for change: Double) -> GuidanceCue.Side {
        switch abs(change) {
        case ..<30: return .ahead
        case 135...: return .behind
        default: return change > 0 ? .right : .left
        }
    }
}
