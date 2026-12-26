import Foundation

/// A value at a moment, for a trend line.
public struct TrendPoint: Equatable, Sendable, Identifiable {
    public var date: Date
    public var value: Double

    public var id: Date { date }

    public init(date: Date, value: Double) {
        self.date = date
        self.value = value
    }
}

/// Everything the Progress tab says about how the runner is developing: fitness and race times
/// with a look ahead, pace at the same heart rate, distance with projections, and training load.
public struct ProgressReport: Sendable {
    /// How far back "now" is compared with, and how far ahead the forecast looks.
    public static let compareWeeks = 8
    public static let forecastWeeks = 8

    public enum Verdict: Equatable, Sendable { case notEnough, improving, steady, easing }

    /// A race time the runner could run today, 8 weeks ago, and in 8 weeks.
    public struct RaceTime: Equatable, Sendable, Identifiable {
        public var distance: RaceDistance
        public var today: Double
        /// Nil without enough runs from back then.
        public var before: Double?
        /// If the current trend goes on. Nil when there is no upward trend.
        public var ahead: Double?

        public var id: String { distance.rawValue }
    }

    /// Distance so far in a month or year, and where it is heading.
    public struct Projection: Equatable, Sendable {
        public var soFar: Double
        /// The total at the end when the runner keeps running as in the last four weeks.
        public var projected: Double?
        /// The whole month or year before, nil when the runs do not go back that far.
        public var previousTotal: Double?
        /// How far it was at the same point of the month or year before.
        public var previousAtThisPoint: Double?
    }

    /// The last 7 days against the usual week of the 4 weeks before.
    public struct Load: Equatable, Sendable {
        public enum Level: Equatable, Sendable { case lighter, steady, building, jump }
        public var lastWeek: Double
        public var usualWeek: Double

        public var ratio: Double { lastWeek / usualWeek }
        public var level: Level {
            switch ratio {
            case ..<0.8: return .lighter
            case ...1.3: return .steady
            case ...1.5: return .building
            default: return .jump
            }
        }
    }

    /// Totals of the shown weeks and of the same stretch of time before them.
    public struct Period: Equatable, Sendable {
        public var distanceMeters: Double
        public var duration: Double
        public var runCount: Int

        public var pace: Pace? { Pace(meters: distanceMeters, seconds: duration) }
    }

    /// One thing worth knowing, in a sentence.
    public struct Insight: Equatable, Sendable, Identifiable {
        public enum Topic: String, Sendable { case raceTime, heart, distance, longRun, consistency, load, tryRecord }
        public var topic: Topic
        /// False for something to watch out for.
        public var isGood: Bool
        public var text: String

        public var id: String { topic.rawValue }
    }

    public let now: Date
    /// Fitness (VDOT) once a week, oldest first, the last one today.
    public let fitness: [TrendPoint]
    /// VDOT gained per week lately. Nil without enough history.
    public let fitnessSlope: Double?
    /// The heart rate `heartPace` is worked out for.
    public let referenceHeartRate: Int?
    /// Seconds per km at `referenceHeartRate`, once a week, oldest first.
    public let heartPace: [TrendPoint]
    public let month: Projection
    public let year: Projection
    /// Kilometers run up to each day of this month and of the month before (index 0 is the 1st).
    public let monthDays: [Double]
    public let previousMonthDays: [Double]
    public let load: Load?

    private let runs: [RunSummary]
    private let calendar: Calendar
    /// - Parameters:
    ///   - analyses: measured GPS tracks: a fast 5 km inside a longer run counts, and hills are evened out.
    ///   - anchor: the fitness the training plan started from. The estimate is scaled to it, so that
    ///     a race time the runner entered, or the coach's check, counts here too.
    public init(runs: [RunSummary], analyses: [UUID: RunAnalysis] = [:], anchor: (date: Date, vdot: Double)? = nil,
                now: Date = Date(), calendar: Calendar = .current) {
        self.now = now
        self.calendar = calendar
        let real = runs.filter { $0.distanceMeters >= 1000 && $0.duration >= 300 && $0.startDate <= now }
            .sorted { $0.startDate < $1.startDate }
        self.runs = real

        // Fitness, one value a week over the last year.
        let efforts = real.compactMap { run in Self.effort(of: run, analysis: analyses[run.id]).map { (run.startDate, $0) } }
        func level(at date: Date) -> Double? {
            let window = efforts.filter { $0.0 <= date && date.timeIntervalSince($0.0) < 56 * Self.day }
            guard window.count >= 3, let first = efforts.first, date.timeIntervalSince(first.0) >= 21 * Self.day else { return nil }
            return window.map(\.1).max()
        }
        let allowance = FitnessAssessor.trainingEffortAllowance
        var adjusted: (Double) -> Double = { $0 * allowance }
        if let anchor, anchor.vdot > 0,
           let then = efforts.filter({ $0.0 <= anchor.date && anchor.date.timeIntervalSince($0.0) < 56 * Self.day }).map(\.1).max() {
            let scale = min(1.5, max(0.9, anchor.vdot / then))
            // Someone who only ran easily before a race is far above their training runs. A later fast
            // run must not be lifted as much, so past the anchor the usual allowance counts again.
            adjusted = { scale <= allowance ? $0 * scale : min($0 * scale, max(anchor.vdot, $0 * allowance)) }
        }
        let dates = (0...52).reversed().map { now.addingTimeInterval(-Double($0) * 7 * Self.day) }
        let fitness = dates.compactMap { date in level(at: date).map { TrendPoint(date: date, value: adjusted($0)) } }
        self.fitness = fitness
        fitnessSlope = Self.slope(fitness, now: now)

        // Pace at the same heart rate.
        let withHeart = real.filter { ($0.averageHeartRate ?? 0) >= 100 && $0.distanceMeters >= 3000 && $0.duration >= 900 }
        let recentRates = withHeart.filter { now.timeIntervalSince($0.startDate) < 84 * Self.day }.compactMap(\.averageHeartRate)
        if recentRates.count >= 3, let typical = Self.median(recentRates) {
            let reference = (typical / 5).rounded() * 5
            let paces = withHeart.compactMap { run -> (Date, Double)? in
                guard let rate = run.averageHeartRate, abs(rate - reference) <= 25 else { return nil }
                var meters = run.distanceMeters
                if let a = analyses[run.id], a.hasTrack, a.distanceMeters > 0, a.flatDistanceMeters > 0 {
                    meters *= a.flatDistanceMeters / a.distanceMeters
                }
                // Speed rises in step with the heart rate above resting.
                let rest = EffortScore.typicalRestingHeartRate
                let speed = meters / run.duration * (reference - rest) / (rate - rest)
                return (run.startDate, 1000 / speed)
            }
            referenceHeartRate = Int(reference)
            heartPace = dates.compactMap { date in
                let window = paces.filter { $0.0 <= date && date.timeIntervalSince($0.0) < 28 * Self.day }.map(\.1)
                guard window.count >= 3, let pace = Self.median(window) else { return nil }
                return TrendPoint(date: date, value: pace)
            }
        } else {
            referenceHeartRate = nil
            heartPace = []
        }

        month = Self.projection(.month, runs: real, now: now, calendar: calendar)
        year = Self.projection(.year, runs: real, now: now, calendar: calendar)
        monthDays = Self.dailySums(monthOf: now, until: now, runs: real, calendar: calendar)
        if let start = calendar.dateInterval(of: .month, for: now)?.start,
           real.first.map({ $0.startDate < start }) == true {
            previousMonthDays = Self.dailySums(monthOf: start.addingTimeInterval(-1), until: start, runs: real, calendar: calendar)
        } else {
            previousMonthDays = []
        }

        // The last 7 days against the 4 weeks before them.
        let ages = real.map { (now.timeIntervalSince($0.startDate) / Self.day, $0.distanceMeters) }
        let lastWeek = ages.filter { $0.0 < 7 }.reduce(0) { $0 + $1.1 }
        let usual = ages.filter { $0.0 >= 7 && $0.0 < 35 }.reduce(0) { $0 + $1.1 } / 4
        load = usual >= 3000 && (ages.first?.0 ?? 0) >= 28 ? Load(lastWeek: lastWeek, usualWeek: usual) : nil
    }

    // MARK: Fitness

    static let day = 86_400.0

    /// The fitness one run shows: its average, or a faster stretch inside it.
    static func effort(of run: RunSummary, analysis: RunAnalysis?) -> Double? {
        var values: [Double?] = []
        if run.distanceMeters >= 3000, run.duration >= 12 * 60 {
            values.append(VDOT.from(meters: run.distanceMeters, seconds: run.duration))
        }
        for distance in EffortDistance.allCases where distance >= .k5 {
            if let best = analysis?.best[distance.rawValue] { values.append(VDOT.from(meters: best.meters, seconds: best.seconds)) }
        }
        // Outside this range it is a walk or a GPS error.
        return values.compactMap { $0 }.filter { $0 > 20 && $0 < 85 }.max()
    }

    /// The straight line through the last 12 weeks, in VDOT per week, kept to what training can do.
    static func slope(_ points: [TrendPoint], now: Date) -> Double? {
        let recent = points.map { ($0.date.timeIntervalSince(now) / (7 * day), $0.value) }.filter { $0.0 >= -12.01 }
        guard recent.count >= 6, let last = recent.last else { return nil }
        let n = Double(recent.count)
        let meanX = recent.reduce(0) { $0 + $1.0 } / n, meanY = recent.reduce(0) { $0 + $1.1 } / n
        let spread = recent.reduce(0) { $0 + ($1.0 - meanX) * ($1.0 - meanX) }
        guard spread > 0 else { return nil }
        let slope = recent.reduce(0) { $0 + ($1.0 - meanX) * ($1.1 - meanY) } / spread
        // About one point every three weeks at best, less for fast runners.
        return min(last.1 > 50 ? 0.2 : 1.0 / 3, slope)
    }

    /// Whether fitness is clearly going up, so that a forecast makes sense.
    public var hasForecast: Bool { (fitnessSlope ?? 0) >= 0.03 && !fitness.isEmpty }

    /// Fitness in `weeks` weeks when the trend goes on. Gains get smaller with time.
    public func forecastFitness(weeks: Double) -> Double? {
        guard hasForecast, let today = fitness.last?.value, let slope = fitnessSlope else { return nil }
        return today + slope * 12 * (1 - exp(-max(0, weeks) / 12))
    }

    private func value(_ points: [TrendPoint], weeksAgo: Int) -> Double? {
        let date = now.addingTimeInterval(-Double(weeksAgo) * 7 * Self.day)
        return points.first { abs($0.date.timeIntervalSince(date)) < Self.day }?.value
    }

    /// Race times for the distances the runner's long runs can carry.
    public var raceTimes: [RaceTime] {
        guard let today = fitness.last?.value else { return [] }
        let before = value(fitness, weeksAgo: Self.compareWeeks)
        let ahead = forecastFitness(weeks: Double(Self.forecastWeeks))
        let longest = longestRun(daysAgo: 0..<84) ?? 0
        return RaceDistance.allCases.compactMap { distance in
            let needed: Double
            switch distance {
            case .fiveK: needed = 0
            case .tenK: needed = 5000
            case .half: needed = 10_000
            case .marathon: needed = 20_000
            }
            guard longest >= needed else { return nil }
            func time(_ vdot: Double) -> Double { VDOT.raceTime(meters: distance.meters, vdot: vdot) }
            return RaceTime(distance: distance, today: time(today), before: before.map(time), ahead: ahead.map(time))
        }
    }

    /// The times possible in the goal race: from staying at today's fitness (slow) to the trend going on (fast).
    /// Nil when the race is over or more than half a year away.
    public func raceDay(for goal: TrainingGoal) -> (fast: Double, slow: Double)? {
        let weeks = goal.raceDate.timeIntervalSince(now) / (7 * Self.day)
        guard weeks > 0, weeks <= 26, let today = fitness.last?.value else { return nil }
        let slow = VDOT.raceTime(meters: goal.distance.meters, vdot: today)
        let fast = forecastFitness(weeks: weeks).map { VDOT.raceTime(meters: goal.distance.meters, vdot: $0) }
        return (fast ?? slow, slow)
    }

    /// Seconds per km gained at the same heart rate over 8 weeks (positive is faster).
    public var heartPaceGain: Double? {
        guard let today = heartPace.last, abs(today.date.timeIntervalSince(now)) < Self.day,
              let before = value(heartPace, weeksAgo: Self.compareWeeks) else { return nil }
        return before - today.value
    }

    /// VDOT points gained over 8 weeks.
    public var fitnessGain: Double? {
        guard let today = value(fitness, weeksAgo: 0), let before = value(fitness, weeksAgo: Self.compareWeeks) else { return nil }
        return today - before
    }

    public var verdict: Verdict {
        // Half a VDOT point is about 20 s over 5 km; 1.5 % of pace at the same heart rate is about 5 s per km.
        let speed = fitnessGain.map { $0 >= 0.5 ? 1 : ($0 <= -0.7 ? -1 : 0) }
        let heart = heartPaceGain.flatMap { gain in
            heartPace.last.map { gain >= 0.015 * $0.value ? 1 : (gain <= -0.02 * $0.value ? -1 : 0) }
        }
        let signs = [speed, heart].compactMap { $0 }
        guard !signs.isEmpty else { return .notEnough }
        let sum = signs.reduce(0, +)
        return sum > 0 ? .improving : (sum < 0 ? .easing : .steady)
    }

    // MARK: Distance

    /// Totals of the last `weeks` calendar weeks up to now, and of the same time before.
    /// The earlier one is nil when the runs do not go back that far.
    public func period(weeks: Int) -> (current: Period, previous: Period?) {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let start = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek),
              let earlier = calendar.date(byAdding: .weekOfYear, value: -weeks, to: start),
              let earlierEnd = calendar.date(byAdding: .weekOfYear, value: -weeks, to: now) else {
            return (Period(distanceMeters: 0, duration: 0, runCount: 0), nil)
        }
        func total(_ from: Date, _ to: Date) -> Period {
            let list = runs.filter { $0.startDate >= from && $0.startDate <= to }
            return Period(distanceMeters: list.reduce(0) { $0 + $1.distanceMeters }, duration: list.reduce(0) { $0 + $1.duration }, runCount: list.count)
        }
        let reachesBack = runs.first.map { $0.startDate < earlier.addingTimeInterval(7 * Self.day) } ?? false
        return (total(start, now), reachesBack ? total(earlier, earlierEnd) : nil)
    }

    private static func projection(_ unit: Calendar.Component, runs: [RunSummary], now: Date, calendar: Calendar) -> Projection {
        guard let span = calendar.dateInterval(of: unit, for: now) else { return Projection(soFar: 0) }
        func sum(_ from: Date, _ to: Date) -> Double {
            runs.filter { $0.startDate >= from && $0.startDate < to }.reduce(0) { $0 + $1.distanceMeters }
        }
        var result = Projection(soFar: sum(span.start, now.addingTimeInterval(1)))
        guard let first = runs.first?.startDate else { return result }
        let history = now.timeIntervalSince(first) / day
        if history >= 14 {
            let days = min(28, history)
            let perDay = sum(now.addingTimeInterval(-days * day), now.addingTimeInterval(1)) / days
            result.projected = result.soFar + perDay * max(0, span.end.timeIntervalSince(now) / day)
        }
        if let previous = calendar.dateInterval(of: unit, for: span.start.addingTimeInterval(-1)),
           first < previous.start.addingTimeInterval(7 * day) {
            result.previousTotal = sum(previous.start, previous.end)
            // The 31st has no twin in a shorter month: the calendar then takes its last day.
            if let samePoint = calendar.date(byAdding: unit, value: -1, to: now) {
                result.previousAtThisPoint = sum(previous.start, min(previous.end, samePoint))
            }
        }
        return result
    }

    private static func dailySums(monthOf date: Date, until: Date, runs: [RunSummary], calendar: Calendar) -> [Double] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let dayCount = calendar.range(of: .day, in: .month, for: date)?.count else { return [] }
        var days = Array(repeating: 0.0, count: until < month.end ? calendar.component(.day, from: until) : dayCount)
        for run in runs where run.startDate >= month.start && run.startDate < month.end {
            let index = calendar.component(.day, from: run.startDate) - 1
            if days.indices.contains(index) { days[index] += run.distanceMeters / 1000 }
        }
        var sum = 0.0
        return days.map { sum += $0; return sum }
    }

    private func longestRun(daysAgo: Range<Double>) -> Double? {
        runs.filter { daysAgo.contains(now.timeIntervalSince($0.startDate) / Self.day) }.map(\.distanceMeters).max()
    }

    // MARK: In words

    public var headline: String {
        switch verdict {
        case .improving: return L10n.tr("You're getting fitter")
        case .steady: return L10n.tr("You're holding your level")
        case .easing: return L10n.tr("Your speed has eased off a little")
        case .notEnough: return L10n.tr("Your trends are building up")
        }
    }

    /// What stands out, most telling first.
    /// - Parameter best: the runner's best times, to spot one that is due.
    public func insights(best: [RaceDistance: Double] = [:]) -> [Insight] {
        var list: [Insight] = []
        func add(_ topic: Insight.Topic, good: Bool = true, _ text: String) {
            list.append(Insight(topic: topic, isGood: good, text: text))
        }
        func percent(_ share: Double) -> String { String(Int((abs(share) * 100).rounded())) }

        if let load, load.level == .jump {
            add(.load, good: false, L10n.tr("You ran %@ %% more in the last 7 days than in a usual week. Keep the next days easy, so your legs can catch up.", percent(load.ratio - 1)))
        }
        if let race = raceTimes.first(where: { $0.distance == .fiveK }), let before = race.before {
            let gain = before - race.today
            if gain >= 5 {
                add(.raceTime, L10n.tr("You could run 5 km about %@ min faster than 8 weeks ago.", RunFormat.duration(gain)))
            } else if gain <= -10 {
                add(.raceTime, good: false, L10n.tr("Your fastest runs lately point to a 5 km time %@ min slower than 8 weeks ago. One faster run a week brings the speed back.", RunFormat.duration(-gain)))
            }
        }
        if let gain = heartPaceGain, let reference = referenceHeartRate {
            if gain >= 3 {
                add(.heart, L10n.tr("At a heart rate of %@ you now run %@ s per km faster than 8 weeks ago. Your heart does the same work for more speed.", "\(reference)", String(Int(gain.rounded()))))
            } else if gain <= -8 {
                add(.heart, good: false, L10n.tr("At a heart rate of %@ you run %@ s per km slower than 8 weeks ago. Heat, tiredness or a cold can do that; easy days help.", "\(reference)", String(Int((-gain).rounded()))))
            }
        }
        // A best time the current fitness should beat.
        let due = raceTimes.compactMap { race -> (RaceTime, Double, Double)? in
            guard let time = best[race.distance], race.today < time * 0.985 else { return nil }
            return (race, time, race.today / time)
        }.min { $0.2 < $1.2 }
        if let (race, time, _) = due {
            add(.tryRecord, L10n.tr("A best time is due: your best %@ is %@, and your runs point to about %@.", race.distance.shortName, RunFormat.duration(time), RunFormat.duration(race.today)))
        }
        // Four weeks against the four before.
        if let first = runs.first, now.timeIntervalSince(first.startDate) >= 53 * Self.day {
            func weekly(_ days: Range<Double>) -> Double {
                runs.filter { days.contains(now.timeIntervalSince($0.startDate) / Self.day) }.reduce(0) { $0 + $1.distanceMeters } / 4
            }
            let recent = weekly(0..<28), earlier = weekly(28..<56)
            if earlier >= 3000 {
                let change = recent / earlier - 1
                if change >= 0.08 {
                    add(.distance, L10n.tr("You run %@ km a week now, %@ %% more than the month before.", RunFormat.kilometersShort(recent), percent(change)))
                } else if change <= -0.2 {
                    add(.distance, good: false, L10n.tr("You run %@ km a week now, %@ %% less than the month before.", RunFormat.kilometersShort(recent), percent(change)))
                }
            }
            if let longest = longestRun(daysAgo: 0..<28), let previous = longestRun(daysAgo: 28..<84), longest >= previous + 500 {
                add(.longRun, L10n.tr("Your long run has grown to %@ km, from %@ km before.", RunFormat.kilometersShort(longest), RunFormat.kilometersShort(previous)))
            }
        }
        if let first = runs.first, now.timeIntervalSince(first.startDate) >= 80 * Self.day {
            let weeks = Dictionary(grouping: runs.map { Int(now.timeIntervalSince($0.startDate) / (7 * Self.day)) }.filter { $0 < 12 }, by: { $0 })
            let regular = weeks.values.filter { $0.count >= 2 }.count
            if regular >= 9 {
                add(.consistency, L10n.tr("You ran at least twice in %@ of the last 12 weeks. That regularity is what makes you better.", "\(regular)"))
            }
        }
        return list
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }
}
