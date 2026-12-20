import Foundation

/// Jack Daniels' running formula: one number ("VDOT") that links race times over
/// different distances and gives training paces. Higher is fitter; beginners are
/// around 30, a 20-minute 5K is about 50.
public enum VDOT {
    /// Oxygen cost of running at `metersPerMinute`.
    static func oxygenCost(metersPerMinute v: Double) -> Double {
        -4.60 + 0.182258 * v + 0.000104 * v * v
    }

    /// Share of VO2max that can be held for a race lasting `minutes`.
    static func sustainableFraction(minutes t: Double) -> Double {
        0.8 + 0.1894393 * exp(-0.012778 * t) + 0.2989558 * exp(-0.1932605 * t)
    }

    /// The VDOT that a race of `meters` in `seconds` shows.
    public static func from(meters: Double, seconds: Double) -> Double? {
        guard meters > 0, seconds > 0 else { return nil }
        let minutes = seconds / 60
        return oxygenCost(metersPerMinute: meters / minutes) / sustainableFraction(minutes: minutes)
    }

    /// Race time in seconds for `meters` at a given VDOT.
    public static func raceTime(meters: Double, vdot: Double) -> Double {
        // Faster runners need less time; search between a world record and a walk.
        var low = meters / 1000 * 150.0, high = meters / 1000 * 900.0
        for _ in 0..<60 {
            let mid = (low + high) / 2
            if (from(meters: meters, seconds: mid) ?? 0) > vdot { low = mid } else { high = mid }
        }
        return (low + high) / 2
    }

    /// Pace in seconds per km when running at `fraction` of the VO2max a VDOT stands for.
    public static func pace(vdot: Double, fraction: Double) -> Double {
        let a = 0.000104, b = 0.182258, c = -4.60 - vdot * fraction
        let v = (-b + (b * b - 4 * a * c).squareRoot()) / (2 * a)
        return 60_000 / v
    }
}

/// A pace range in seconds per km. `fast` is the smaller number.
public struct PaceRange: Codable, Equatable, Sendable {
    public var fast: Double
    public var slow: Double

    public init(fast: Double, slow: Double) {
        self.fast = min(fast, slow)
        self.slow = max(fast, slow)
    }

    public init(around pace: Double, spread: Double = 5) {
        self.init(fast: pace - spread, slow: pace + spread)
    }

    /// "5:40–6:05".
    public var formatted: String {
        let f = Pace(secondsPerKilometer: fast).formatted, s = Pace(secondsPerKilometer: slow).formatted
        return f == s ? f : "\(f)–\(s)"
    }

    /// The pace halfway between fast and slow.
    public var middle: Double { (fast + slow) / 2 }

    /// Whether a pace is inside the range, with a little give either side.
    public func contains(_ secondsPerKilometer: Double, tolerance: Double = 5) -> Bool {
        secondsPerKilometer >= fast - tolerance && secondsPerKilometer <= slow + tolerance
    }
}

/// The paces each kind of session is run at.
public struct TrainingPaces: Codable, Equatable, Sendable {
    public var vdot: Double
    public var easy: PaceRange
    public var long: PaceRange
    public var marathon: PaceRange
    public var threshold: PaceRange
    public var interval: PaceRange
    public var repetition: PaceRange
    /// The pace that reaches the goal time, or the predicted race pace without one.
    public var race: PaceRange

    public init(vdot: Double, raceMeters: Double, targetTime: Double?) {
        self.vdot = vdot
        let p = { (fraction: Double) in VDOT.pace(vdot: vdot, fraction: fraction) }
        // Shares of VO2max fitted to Daniels' published pace tables.
        easy = PaceRange(fast: p(0.71), slow: p(0.63))
        long = PaceRange(fast: p(0.70), slow: p(0.64))
        marathon = PaceRange(around: p(0.81))
        threshold = PaceRange(around: p(0.90))
        interval = PaceRange(around: p(1.0))
        repetition = PaceRange(around: p(1.10))
        let raceSeconds = targetTime ?? VDOT.raceTime(meters: raceMeters, vdot: vdot)
        race = PaceRange(around: raceSeconds / (raceMeters / 1000), spread: 3)
    }
}

/// Something the assessment noticed: a strength to keep, or an area to work on.
public struct Finding: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case strength, focus }
    public enum Area: String, Codable, Sendable { case volume, endurance, consistency, speed, easyEffort, trend, goal, start, data }

    public var kind: Kind
    public var area: Area
    public var title: String
    public var detail: String

    public var id: String { kind.rawValue + area.rawValue }
}

/// The coach's check of the data before a plan is built: problems it found in the runs
/// (duplicates, GPS glitches, walks logged as runs) and the starting point it recommends.
public struct PlanCalibration: Codable, Equatable, Sendable {
    /// Weekly distance the plan should start from, in km.
    public var weeklyKm: Double
    /// The longest run the runner can be counted on for today, in km.
    public var longestRunKm: Double
    /// Fitness estimate, or 0 when the coach sees no reason to change the app's.
    public var vdot: Double
    /// Problems found in the data, one sentence each. Empty when the data looks right.
    public var dataIssues: [String]

    public init(weeklyKm: Double, longestRunKm: Double, vdot: Double, dataIssues: [String]) {
        self.weeklyKm = weeklyKm
        self.longestRunKm = longestRunKm
        self.vdot = vdot
        self.dataIssues = dataIssues
    }
}

/// Where the runner is at today, worked out from their runs in Apple Health.
public struct FitnessAssessment: Codable, Equatable, Sendable {
    public var assessedAt: Date
    /// Runs in the last 4 weeks.
    public var runsLast4Weeks: Int
    /// Average weekly distance over the last 4 weeks, in km.
    public var weeklyKmLast4: Double
    /// Average weekly distance over the last 12 weeks, in km.
    public var weeklyKmLast12: Double
    /// The longest run of the last 8 weeks, in km.
    public var longestRunKm: Double
    /// Average runs per week over the last 8 weeks.
    public var runsPerWeek: Double
    /// Share of the last 8 weeks with at least two runs, 0 to 1.
    public var consistency: Double
    /// Fitness estimated from the best recent effort, nil without enough runs.
    public var vdot: Double?
    /// The run the VDOT estimate comes from.
    public var bestEffortDescription: String?
    /// Predicted time for the goal race at today's fitness, in seconds.
    public var predictedTime: Double?
    public var findings: [Finding]
    /// Copies of the same run from several apps that were merged before assessing.
    /// Optional so plans saved by older versions still load.
    public var duplicatesMerged: Int?
    /// Set when the coach checked the data and corrected the starting point.
    public var calibrated: Bool?

    public var strengths: [Finding] { findings.filter { $0.kind == .strength } }
    public var focusAreas: [Finding] { findings.filter { $0.kind == .focus } }

    public func has(_ area: Finding.Area, _ kind: Finding.Kind = .focus) -> Bool {
        findings.contains { $0.area == area && $0.kind == kind }
    }

    /// A VDOT to plan with: the estimate, or a gentle default for someone with no data.
    public var planningVDOT: Double { vdot ?? 32 }
}

public enum FitnessAssessor {
    /// Training runs are not races: the best one is taken as about 4% short of an all-out effort.
    static let trainingEffortAllowance = 1.04

    /// Looks at the last 12 weeks of runs before `now` and judges them against the goal.
    /// `duplicatesMerged` is how many extra copies of runs were removed before (shown to the
    /// runner and the coach). A coach calibration replaces the numbers it covers.
    public static func assess(runs: [RunSummary], goal: TrainingGoal, now: Date, calendar: Calendar = .current,
                              duplicatesMerged: Int = 0, calibration: PlanCalibration? = nil) -> FitnessAssessment {
        let runs = RunStats.mergeDuplicates(runs).runs
        let day = 86_400.0
        let real = runs.filter { $0.distanceMeters >= 1000 && $0.duration >= 300 && $0.startDate <= now }
        let last4 = real.filter { now.timeIntervalSince($0.startDate) < 28 * day }
        let last8 = real.filter { now.timeIntervalSince($0.startDate) < 56 * day }
        let last12 = real.filter { now.timeIntervalSince($0.startDate) < 84 * day }
        let km = { (list: [RunSummary]) in list.reduce(0) { $0 + $1.distanceMeters } / 1000 }

        var weekCounts: [Int: Int] = [:]
        for run in last8 {
            let week = Int(now.timeIntervalSince(run.startDate) / (7 * day))
            weekCounts[week, default: 0] += 1
        }
        let consistentWeeks = weekCounts.values.filter { $0 >= 2 }.count

        // Fitness from the best effort of the last 8 weeks. Training runs are rarely
        // all-out, so a small allowance is added; a recent race says more and wins.
        var bestVDOT: Double?
        var bestRun: RunSummary?
        for run in last8 where run.distanceMeters >= 3000 && run.duration >= 12 * 60 {
            guard let v = VDOT.from(meters: run.distanceMeters, seconds: run.duration), v > 20, v < 85 else { continue }
            if v > (bestVDOT ?? 0) { bestVDOT = v; bestRun = run }
        }
        var effortText = bestRun.map { L10n.tr("your %@ km in %@", RunFormat.kilometersShort($0.distanceMeters), RunFormat.duration($0.duration)) }
        bestVDOT = bestVDOT.map { $0 * trainingEffortAllowance }
        if let meters = goal.recentRaceMeters, let seconds = goal.recentRaceSeconds,
           let race = VDOT.from(meters: meters, seconds: seconds), race > 20, race < 85 {
            bestVDOT = race
            effortText = L10n.tr("your recent %@ km race in %@", "\(RunFormat.kilometersShort(meters))", "\(RunFormat.duration(seconds))")
        }

        var assessment = FitnessAssessment(
            assessedAt: now,
            runsLast4Weeks: last4.count,
            weeklyKmLast4: km(last4) / 4,
            weeklyKmLast12: km(last12) / 12,
            longestRunKm: (last8.map(\.distanceMeters).max() ?? 0) / 1000,
            runsPerWeek: Double(last8.count) / 8,
            consistency: Double(consistentWeeks) / 8,
            vdot: bestVDOT.map { ($0 * 10).rounded() / 10 },
            bestEffortDescription: effortText,
            predictedTime: bestVDOT.map { VDOT.raceTime(meters: goal.distance.meters, vdot: $0) },
            findings: []
        )
        assessment.duplicatesMerged = duplicatesMerged
        if let calibration {
            assessment.calibrated = true
            if calibration.weeklyKm > 0 {
                assessment.weeklyKmLast4 = calibration.weeklyKm
                assessment.weeklyKmLast12 = min(assessment.weeklyKmLast12, calibration.weeklyKm * 1.2)
            }
            if calibration.longestRunKm > 0 { assessment.longestRunKm = calibration.longestRunKm }
            if calibration.vdot >= 20 && calibration.vdot <= 85 {
                assessment.vdot = (calibration.vdot * 10).rounded() / 10
                assessment.predictedTime = VDOT.raceTime(meters: goal.distance.meters, vdot: calibration.vdot)
                assessment.bestEffortDescription = L10n.tr("your coach's check of your runs")
            }
        }
        assessment.findings = findings(for: assessment, runs: last8, olderRuns: last12.filter { !last4.contains($0) }, recentRuns: last4, goal: goal, now: now)
        var dataNotes: [String] = []
        if duplicatesMerged > 0 {
            dataNotes.append(duplicatesMerged == 1
                ? L10n.tr("1 run was in Apple Health more than once (for example from Strava and Runna as well as the Watch) and counted once.")
                : L10n.tr("%@ runs were in Apple Health more than once (for example from Strava and Runna as well as the Watch) and counted once.", "\(duplicatesMerged)"))
        }
        dataNotes += calibration?.dataIssues ?? []
        if !dataNotes.isEmpty {
            assessment.findings.insert(Finding(kind: .focus, area: .data, title: L10n.tr("Data checked"), detail: dataNotes.joined(separator: " ")), at: 0)
        }
        return assessment
    }

    static func findings(for a: FitnessAssessment, runs last8: [RunSummary], olderRuns: [RunSummary], recentRuns: [RunSummary], goal: TrainingGoal, now: Date) -> [Finding] {
        var list: [Finding] = []
        let distance = goal.distance
        let km = { (v: Double) in String(format: "%.0f", v) }

        if last8.count < 3 {
            list.append(Finding(kind: .focus, area: .start, title: L10n.tr("Starting fresh"),
                                detail: L10n.tr("There are only %@ runs in the last 8 weeks, so the plan starts gently and builds the habit first. Paces will sharpen as your runs come in.", "\(last8.count)")))
            return list
        }

        // Volume against what the race asks for.
        if a.weeklyKmLast4 >= distance.baseWeeklyKm * 1.2 {
            list.append(Finding(kind: .strength, area: .volume, title: L10n.tr("Solid weekly volume"),
                                detail: L10n.tr("You average %@ km a week, more than a %@ build needs to start. That base lets the plan add quality early.", "\(km(a.weeklyKmLast4))", "\(distance.name)")))
        } else if a.weeklyKmLast4 < distance.baseWeeklyKm * 0.7 {
            list.append(Finding(kind: .focus, area: .volume, title: L10n.tr("Build weekly distance"),
                                detail: L10n.tr("You average %@ km a week; around %@ km is a comfortable base for a %@. The plan adds distance by small steps, with an easier week every fourth.", "\(km(a.weeklyKmLast4))", "\(km(distance.baseWeeklyKm))", "\(distance.name)")))
        }

        // Long run against the plan's peak long run.
        let longReady = distance.peakLongRunKm * 0.6
        if a.longestRunKm >= longReady {
            list.append(Finding(kind: .strength, area: .endurance, title: L10n.tr("Long runs are there"),
                                detail: L10n.tr("Your longest recent run is %@ km. The endurance for a %@ is already taking shape.", String(format: "%.1f", locale: Locale.current, a.longestRunKm), distance.name)))
        } else if a.longestRunKm < distance.peakLongRunKm * 0.45 {
            list.append(Finding(kind: .focus, area: .endurance, title: L10n.tr("Endurance"),
                                detail: L10n.tr("Your longest recent run is %@ km; the plan works up to %@ km. The long run grows a little each week and is the session not to skip.", String(format: "%.1f", locale: Locale.current, a.longestRunKm), km(distance.peakLongRunKm))))
        }

        // Consistency.
        if a.consistency >= 0.75 {
            list.append(Finding(kind: .strength, area: .consistency, title: L10n.tr("Very consistent"),
                                detail: L10n.tr("You ran at least twice in %@ of the last 8 weeks. Consistency is what makes a plan work.", "\(Int((a.consistency * 8).rounded()))")))
        } else if a.consistency < 0.5 {
            list.append(Finding(kind: .focus, area: .consistency, title: L10n.tr("Run more regularly"),
                                detail: L10n.tr("Only %@ of the last 8 weeks had two or more runs. Regular, shorter runs beat occasional big ones, so the plan spreads the work over %@ runs a week.", "\(Int((a.consistency * 8).rounded()))", "\(goal.runsPerWeek)")))
        }

        // Pace variety: everything at the same speed is a common plateau.
        let paces = last8.compactMap { $0.pace?.secondsPerKilometer }
        if paces.count >= 6 {
            let mean = paces.reduce(0, +) / Double(paces.count)
            let spread = (paces.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(paces.count)).squareRoot() / mean
            if spread < 0.035 {
                list.append(Finding(kind: .focus, area: .speed, title: L10n.tr("Same pace every run"),
                                    detail: L10n.tr("Your runs are all within a few seconds per km of each other. Mixing truly easy days with a few faster sessions is the quickest way to get fitter, and the plan does exactly that.")))
            }
        }

        // Easy runs too hard: slow runs with nearly the heart rate of fast ones.
        let withHR = last8.filter { $0.averageHeartRate != nil && $0.pace != nil }
            .sorted { $0.pace!.secondsPerKilometer < $1.pace!.secondsPerKilometer }
        if withHR.count >= 6 {
            let third = withHR.count / 3
            let fastHR = withHR.prefix(third).compactMap(\.averageHeartRate).reduce(0, +) / Double(third)
            let slowHR = withHR.suffix(third).compactMap(\.averageHeartRate).reduce(0, +) / Double(third)
            if slowHR >= fastHR - 4 {
                list.append(Finding(kind: .focus, area: .easyEffort, title: L10n.tr("Easy runs aren't easy"),
                                    detail: L10n.tr("Your slower runs have almost the same heart rate (%@ bpm) as your faster ones (%@ bpm). Easy days should feel chatty; that is where endurance is built and what leaves energy for the hard days.", "\(Int(slowHR))", "\(Int(fastHR))")))
            } else if fastHR - slowHR >= 10 {
                list.append(Finding(kind: .strength, area: .easyEffort, title: L10n.tr("Good easy-hard balance"),
                                    detail: L10n.tr("Your easy runs stay well below the heart rate of your faster ones (%@ vs %@ bpm). Keep that up.", "\(Int(slowHR))", "\(Int(fastHR))")))
            }
        }

        // Getting faster?
        let bestOf = { (list: [RunSummary]) -> Double? in
            list.filter { $0.distanceMeters >= 3000 }.compactMap { VDOT.from(meters: $0.distanceMeters, seconds: $0.duration) }.max()
        }
        if let recent = bestOf(recentRuns), let older = bestOf(olderRuns), recent - older >= 1 {
            list.append(Finding(kind: .strength, area: .trend, title: L10n.tr("Getting faster"),
                                detail: L10n.tr("Your best runs of the last 4 weeks are quicker than those before. Fitness is moving the right way.")))
        }

        // Is the target realistic in the time available?
        if let target = goal.targetTime, let vdot = a.vdot {
            let needed = VDOT.from(meters: distance.meters, seconds: target) ?? vdot
            let weeks = max(1, goal.raceDate.timeIntervalSince(now) / (7 * 86_400))
            // Roughly one VDOT point every three weeks of good training, less once fit.
            let possible = weeks / 3 * (vdot > 50 ? 0.6 : 1)
            if needed - vdot > possible + 1 {
                list.append(Finding(kind: .focus, area: .goal, title: L10n.tr("Ambitious target"),
                                    detail: L10n.tr("%@ asks for more than the weeks available usually give. The plan trains toward it, and adjusts the race pace as your runs show what is realistic.", "\(RunFormat.duration(target))")))
            } else if needed <= vdot {
                list.append(Finding(kind: .strength, area: .goal, title: L10n.tr("Target within reach"),
                                    detail: L10n.tr("Your recent runs already point to %@ or better. You could aim higher.", "\(RunFormat.duration(VDOT.raceTime(meters: distance.meters, vdot: vdot)))")))
            }
        }
        return list
    }
}
