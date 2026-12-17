import Foundation

/// Runs that Apple Health holds more than once, for example the same run recorded by
/// the Watch and then synced back in by Strava and Runna.
public struct DuplicateGroup: Equatable, Sendable {
    /// The copy that is kept: the original recording when it can be told apart.
    public var kept: RunSummary
    /// The other copies, left out of history, charts and plans.
    public var dropped: [RunSummary]
}

extension RunStats {
    /// Merges runs whose times overlap into one, whatever app wrote them. Two runs count
    /// as the same when their time windows overlap by at least half of the shorter one, or
    /// they start within five minutes of each other with distances within 20%.
    /// Returns the cleaned runs, newest first, and the groups that were merged.
    public static func mergeDuplicates(_ runs: [RunSummary]) -> (runs: [RunSummary], duplicates: [DuplicateGroup]) {
        let sorted = runs.sorted { $0.startDate < $1.startDate }
        var groups: [[RunSummary]] = []
        for run in sorted {
            if var last = groups.last, last.contains(where: { isSameRun($0, run) }) {
                last.append(run)
                groups[groups.count - 1] = last
            } else {
                groups.append([run])
            }
        }
        var kept: [RunSummary] = []
        var duplicates: [DuplicateGroup] = []
        for group in groups {
            guard group.count > 1 else {
                kept.append(group[0])
                continue
            }
            let best = group.max { preference($0) < preference($1) }!
            var merged = best
            // Fill in what the kept copy lacks from the others.
            if merged.averageHeartRate == nil || merged.activeEnergyKilocalories == nil {
                merged = RunSummary(id: best.id, startDate: best.startDate, duration: best.duration, distanceMeters: best.distanceMeters,
                                    averageHeartRate: best.averageHeartRate ?? group.compactMap(\.averageHeartRate).first,
                                    activeEnergyKilocalories: best.activeEnergyKilocalories ?? group.compactMap(\.activeEnergyKilocalories).first,
                                    sourceName: best.sourceName)
            }
            kept.append(merged)
            duplicates.append(DuplicateGroup(kept: merged, dropped: group.filter { $0.id != best.id }))
        }
        return (kept.sorted { $0.startDate > $1.startDate }, duplicates.sorted { $0.kept.startDate > $1.kept.startDate })
    }

    static func isSameRun(_ a: RunSummary, _ b: RunSummary) -> Bool {
        let aEnd = a.startDate.addingTimeInterval(max(a.duration, 1))
        let bEnd = b.startDate.addingTimeInterval(max(b.duration, 1))
        let overlap = min(aEnd, bEnd).timeIntervalSince(max(a.startDate, b.startDate))
        if overlap > 0 && overlap >= 0.5 * min(a.duration, b.duration) { return true }
        let startGap = abs(a.startDate.timeIntervalSince(b.startDate))
        let longer = max(a.distanceMeters, b.distanceMeters)
        let similar = longer > 0 && abs(a.distanceMeters - b.distanceMeters) / longer <= 0.2
        return startGap <= 300 && similar
    }

    /// Which copy of a run to keep: the device that recorded it beats an app that imported it.
    static func preference(_ run: RunSummary) -> Int {
        let source = run.sourceName.lowercased()
        var score = 0
        if source.contains("watch") || source.contains("runtrack") { score += 4 }
        if source.contains("strava") || source.contains("runna") || source.contains("garmin") || source.contains("nike") { score -= 1 }
        if run.averageHeartRate != nil { score += 2 }
        if run.activeEnergyKilocalories != nil { score += 1 }
        return score
    }
}
