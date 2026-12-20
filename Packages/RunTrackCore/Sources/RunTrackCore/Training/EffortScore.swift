import Foundation

/// How hard a run was, on Apple's 1 to 10 effort scale (the "Effort" rating in the Fitness app).
///
/// Apple Health's Training Load only counts workouts that carry such a rating. Apple's own
/// Workout app rates its runs by itself; RunTrack estimates one from heart rate (or, without
/// heart rate, from pace against the runner's threshold pace) and saves it with the run.
public enum EffortScore {
    /// Apple's four bands: 1–3 easy, 4–6 moderate, 7–8 hard, 9–10 all out.
    public enum Band: Sendable { case easy, moderate, hard, allOut }

    public static func band(for score: Int) -> Band {
        switch score {
        case ...3: return .easy
        case 4...6: return .moderate
        case 7...8: return .hard
        default: return .allOut
        }
    }

    /// The band's name, as the Fitness app shows it.
    public static func label(for score: Int, language: AppLanguage = .current) -> String {
        // Spelled out here: "Easy" and "Hard" already have other translations (easy run, hard session).
        let german = language == .german
        switch band(for: score) {
        case .easy: return german ? "Leicht" : "Easy"
        case .moderate: return german ? "Moderat" : "Moderate"
        case .hard: return german ? "Hart" : "Hard"
        case .allOut: return german ? "Maximal" : "All out"
        }
    }

    /// The resting heart rate used when Health has none.
    public static let typicalRestingHeartRate: Double = 60

    /// The estimated rating, from 1 to 10, or nil when there is nothing to go on (no heart rate
    /// and no known threshold pace).
    ///
    /// - Heart rate: each reading is placed in the runner's heart rate reserve (between resting
    ///   and max heart rate) and turned into an effort; the run's intensity mixes the time-weighted
    ///   average with the hardest tenth, so intervals count as harder than their average.
    /// - Without heart rate: the average pace against threshold pace (about one hour's race pace).
    /// - Long runs feel harder than their intensity: up to 2 points more after 45 minutes.
    public static func estimate(heartRates: [HeartRateSample], duration: Double, distanceMeters: Double,
                                maxHeartRate: Double?, restingHeartRate: Double? = nil,
                                thresholdPace: Double? = nil) -> Int? {
        guard duration >= 60 else { return nil }
        let intensity: Double
        if let fromHeart = heartIntensity(heartRates, maxHeartRate: maxHeartRate, restingHeartRate: restingHeartRate) {
            intensity = fromHeart
        } else if let thresholdPace, thresholdPace > 0, distanceMeters >= 200 {
            let pace = duration / (distanceMeters / 1000)
            intensity = interpolate(thresholdPace / pace, paceScale)
        } else {
            return nil
        }
        let minutes = duration / 60
        var score = intensity
        if minutes > 45 { score += min(2, (minutes - 45) / 60) }
        if minutes < 15 { score -= 0.5 }
        return Int(min(10, max(1, score)).rounded())
    }

    /// Heart rate reserve fraction to effort.
    static let heartScale: [(Double, Double)] = [(0.4, 1), (0.5, 2), (0.6, 3), (0.7, 4.5), (0.8, 6.5), (0.9, 8.5), (1.0, 10)]
    /// Speed against threshold speed to effort.
    static let paceScale: [(Double, Double)] = [(0.7, 2), (0.8, 3.5), (0.88, 5), (0.95, 6.5), (1.0, 7.5), (1.05, 8.5), (1.12, 10)]

    static func heartIntensity(_ samples: [HeartRateSample], maxHeartRate: Double?, restingHeartRate: Double?) -> Double? {
        let readings = samples.filter { $0.beatsPerMinute >= 30 && $0.beatsPerMinute <= 240 }.sorted { $0.timestamp < $1.timestamp }
        guard readings.count >= 5 else { return nil }
        let rest = restingHeartRate.flatMap { $0 >= 30 && $0 <= 100 ? $0 : nil } ?? typicalRestingHeartRate
        // Without a known max, the run's own peak stands in, set a little higher since few runs reach it.
        let peak = readings.map(\.beatsPerMinute).max() ?? 0
        let maximum = max(maxHeartRate ?? peak / 0.95, peak, rest + 40)
        let efforts = readings.map { interpolate(($0.beatsPerMinute - rest) / (maximum - rest), heartScale) }

        var weighted = 0.0, total = 0.0
        for i in readings.indices {
            let gap = i + 1 < readings.count ? readings[i + 1].timestamp.timeIntervalSince(readings[i].timestamp) : 5
            let weight = min(max(gap, 1), 30)
            weighted += efforts[i] * weight
            total += weight
        }
        let mean = weighted / total
        let sorted = efforts.sorted()
        let hardest = sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.9))]
        return 0.7 * mean + 0.3 * hardest
    }

    static func interpolate(_ x: Double, _ scale: [(Double, Double)]) -> Double {
        guard let first = scale.first, let last = scale.last else { return x }
        if x <= first.0 { return first.1 }
        if x >= last.0 { return last.1 }
        for (a, b) in zip(scale, scale.dropFirst()) where x <= b.0 {
            return a.1 + (b.1 - a.1) * (x - a.0) / (b.0 - a.0)
        }
        return last.1
    }
}
