import Foundation

/// When to take an energy gel or a few gulps of sports drink on a run.
///
/// Common sports-nutrition advice: under an hour the body's own stores are enough. From about an
/// hour on, carbohydrate helps, roughly 30 to 60 g an hour (a gel is about 20 to 30 g). The first
/// one goes in early, around 40 minutes, because it takes a while to work, then one every
/// 30 minutes, always with some water. Nothing in the last 15 minutes, as it would come too late.
public struct FuelPlan: Equatable, Sendable {
    /// Minutes into the run for each gel (or drink).
    public let times: [Double]
    /// The run is a bit over an hour: fuel helps but is not needed.
    public let isOptional: Bool
    /// The expected moving time this plan was made for, in seconds.
    public let expectedSeconds: Double

    public static let firstMinute: Double = 40
    public static let everyMinutes: Double = 30
    /// No fuel is needed below this many minutes.
    public static let neededFromMinute: Double = 60
    /// Above this, fuel is recommended, not just optional.
    public static let recommendedFromMinute: Double = 75

    public init(expectedSeconds: Double) {
        self.expectedSeconds = expectedSeconds
        let minutes = expectedSeconds / 60
        guard minutes >= Self.neededFromMinute else {
            times = []
            isOptional = false
            return
        }
        var list: [Double] = []
        var t = Self.firstMinute
        while t <= minutes - 15 {
            list.append(t)
            t += Self.everyMinutes
        }
        times = list
        isOptional = minutes < Self.recommendedFromMinute
    }

    /// For a plan session, from its steps (or its distance at an easy jog when the steps have no pace).
    public init(session: PlannedSession) {
        self.init(expectedSeconds: Self.expectedSeconds(session))
    }

    public var needsFuel: Bool { !times.isEmpty }
    public var gels: Int { times.count }

    /// "Take 2 gels (or your drink mix) and some water: at 40 and 70 minutes."
    public var summary: String? {
        guard needsFuel else { return nil }
        let at = times.map { "\(Int($0))" }
        let list = at.count == 1 ? at[0] : at.dropLast().joined(separator: ", ") + " " + L10n.tr("and") + " " + at.last!
        if isOptional {
            return L10n.tr("Over an hour: a gel at %@ minutes can help, with a few sips of water.", list)
        }
        return gels == 1
            ? L10n.tr("Take 1 gel (or your drink mix) and water. Have it at %@ minutes.", list)
            : L10n.tr("Take %@ gels (or your drink mix) and water. Have one at %@ minutes.", "\(gels)", list)
    }

    /// Short text for the Watch: "2 gels · 40, 70 min".
    public var shortText: String? {
        guard needsFuel else { return nil }
        let at = times.map { "\(Int($0))" }.joined(separator: ", ")
        return gels == 1 ? L10n.tr("1 gel · %@ min", at) : L10n.tr("%@ gels · %@ min", "\(gels)", at)
    }

    /// How long a session should take, in seconds.
    public static func expectedSeconds(_ session: PlannedSession) -> Double {
        var total = 0.0
        var meters = 0.0
        for step in session.steps {
            if let seconds = step.seconds {
                total += seconds
            } else if let m = step.meters {
                meters += m
                total += m / 1000 * (step.pace.map { ($0.fast + $0.slow) / 2 } ?? easyJog)
            }
        }
        // Distance the steps leave out (or no steps at all), at an easy jog.
        let rest = session.distanceKm * 1000 - meters
        if total == 0 || rest > 500 { total += max(0, rest) / 1000 * easyJog }
        return total
    }

    /// An easy pace for a runner who is still building up, in seconds per kilometer.
    static let easyJog: Double = 400
}

/// Spoken fuel reminders during a run.
struct FuelReminder: Sendable {
    /// Minutes into the run when to remind, for a run of known length; nil for a free run.
    private let times: [Double]?
    private var said = 0

    init(plan: FuelPlan?) {
        times = plan?.times
    }

    /// When the next reminder is due, in seconds into the run.
    var nextDue: Double? {
        if let times { return said < times.count ? times[said] * 60 : nil }
        return (45 + Double(said) * FuelPlan.everyMinutes) * 60
    }

    /// The reminder due at `t` seconds, if any. A free run reminds at 45 minutes (worded for a
    /// run that may go on past an hour), then every 30 minutes.
    mutating func cue(at t: Double) -> String? {
        let minutes = t / 60
        if let times {
            guard said < times.count, minutes >= times[said] else { return nil }
            said += 1
            // Skip any that were missed (a long pause, say), so only one is said.
            while said < times.count, minutes >= times[said] { said += 1 }
            let left = times.count - said
            return left == 0
                ? L10n.tr("Time to fuel: take your gel or a few gulps of your drink, with some water.")
                : L10n.tr("Time to fuel: take a gel or a few gulps of your drink, with some water. Next one in %@ minutes.", "\(Int(FuelPlan.everyMinutes))")
        }
        let due = 45 + Double(said) * FuelPlan.everyMinutes
        guard minutes >= due else { return nil }
        let first = said == 0
        said = Int((minutes - 45) / FuelPlan.everyMinutes) + 1
        return first
            ? L10n.tr("45 minutes. If you're going past an hour, take a gel or some of your drink now, with water.")
            : L10n.tr("Time to fuel: take a gel or a few gulps of your drink, with some water.")
    }
}
