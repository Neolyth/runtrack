import Foundation

/// A session's steps grouped the way a runner thinks of them: "warm up, 6 × (800 m fast, 90 s jog),
/// cool down" instead of thirteen steps in a row.
public struct SessionOutline: Equatable, Sendable {
    /// Where one step of the flat list sits.
    public struct Position: Codable, Equatable, Sendable {
        /// Index into `blocks`.
        public var block: Int
        /// 1 for the first time round.
        public var rep: Int
        /// How often the block is run. 1 for steps that are not repeated.
        public var repeats: Int
        /// Index into the block's steps.
        public var step: Int

        public init(block: Int, rep: Int, repeats: Int, step: Int) {
            self.block = block
            self.rep = rep
            self.repeats = repeats
            self.step = step
        }
    }

    public let blocks: [StepBlock]
    /// One position per step of the flat list.
    public let positions: [Position]

    public init(steps: [WorkoutStep]) {
        blocks = SessionBuilder.blocks(from: steps)
        var positions: [Position] = []
        for (b, block) in blocks.enumerated() {
            for rep in 1...block.repeats {
                var count = block.steps.count
                if rep == block.repeats && block.repeats > 1 && block.skipLastRecovery {
                    while count > 0, block.steps[count - 1].kind == .recover { count -= 1 }
                }
                for i in 0..<count { positions.append(Position(block: b, rep: rep, repeats: block.repeats, step: i)) }
            }
        }
        self.positions = positions
    }

    public var hasRepeats: Bool { blocks.contains { $0.repeats > 1 } }

    /// The step's own name, without "2 of 6".
    public func label(at index: Int) -> String? {
        guard positions.indices.contains(index) else { return nil }
        let p = positions[index]
        return blocks[p.block].steps[p.step].label
    }
}

/// One step as it was really run. The Watch and the iPhone save these with the workout in
/// Apple Health, so the run page can show every repeat.
public struct RecordedStep: Codable, Equatable, Sendable {
    public var step: WorkoutStep
    public var position: SessionOutline.Position
    /// Moving time and distance.
    public var seconds: Double
    public var meters: Double
    /// False when the runner skipped on or stopped before the end of the step.
    public var completed: Bool
    public var start: Date
    public var end: Date
    public var averageHeartRate: Double?

    public init(step: WorkoutStep, position: SessionOutline.Position, seconds: Double, meters: Double, completed: Bool,
                start: Date, end: Date, averageHeartRate: Double? = nil) {
        self.step = step
        self.position = position
        self.seconds = seconds
        self.meters = meters
        self.completed = completed
        self.start = start
        self.end = end
        self.averageHeartRate = averageHeartRate
    }

    public var pace: Pace? { meters >= 20 ? Pace(meters: meters, seconds: seconds) : nil }

    /// How the pace compares to the target. `.none` without a target, for recoveries, and for
    /// steps too short for GPS to measure.
    public var verdict: SessionGuide.PaceFeedback {
        guard step.kind != .recover, let range = step.pace, meters >= 200, seconds >= 40,
              let pace = pace?.secondsPerKilometer else { return .none }
        // A few meters of GPS error weigh more on a short repeat.
        if range.contains(pace, tolerance: meters < 700 ? 8 : 5) { return .onPace }
        return pace < range.fast ? .tooFast : .tooSlow
    }

    /// The key under which a step is saved in a workout event's metadata.
    public static let metadataKey = "RunTrackStep"

    public var encoded: String? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) }
    }

    public static func decode(_ text: String) -> RecordedStep? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        return try? decoder.decode(RecordedStep.self, from: Data(text.utf8))
    }
}

/// How a structured session went, repeat by repeat, and what to do differently next time.
public struct SessionReview: Equatable, Sendable {
    public let steps: [RecordedStep]
    /// The steps were worked out from the GPS track afterwards, not marked during the run.
    public let isEstimate: Bool
    /// The fast parts were found by their speed alone; no plan was followed.
    public let isDetected: Bool
    /// "5 of 6 on pace."
    public let headline: String
    /// What stood out, at most three sentences.
    public let notes: [String]
    /// One thing to do next time.
    public let nextTime: String?

    /// The repeated efforts, or the paced parts of a session without repeats.
    public var efforts: [RecordedStep] { Self.efforts(in: steps) }
    public var hasRepeats: Bool { steps.contains { $0.position.repeats > 1 } }

    /// Nil when there is nothing to say about the parts, like on a plain easy run.
    public init?(steps recorded: [RecordedStep], heartRates: [HeartRateSample] = [], isEstimate: Bool = false, isDetected: Bool = false) {
        let steps = Self.addHeartRates(heartRates, to: recorded)
        let efforts = Self.efforts(in: steps)
        guard steps.count >= 2, !efforts.isEmpty else { return nil }
        self.steps = steps
        self.isEstimate = isEstimate
        self.isDetected = isDetected
        let words = Self.words(steps: steps, efforts: efforts, heartRates: heartRates)
        headline = isDetected ? L10n.tr("%@ fast parts found.", "\(efforts.count)") : words.headline
        notes = Array(words.notes.prefix(3))
        nextTime = words.nextTime
    }

    static func efforts(in steps: [RecordedStep]) -> [RecordedStep] {
        let repeated = steps.filter { $0.position.repeats > 1 && $0.step.kind == .run }
        return repeated.isEmpty ? steps.filter { $0.step.kind == .run && $0.step.pace != nil } : repeated
    }

    static func addHeartRates(_ samples: [HeartRateSample], to steps: [RecordedStep]) -> [RecordedStep] {
        guard !samples.isEmpty else { return steps }
        return steps.map { step in
            let beats = samples.filter { $0.timestamp >= step.start && $0.timestamp <= step.end }.map(\.beatsPerMinute)
            guard !beats.isEmpty else { return step }
            var step = step
            step.averageHeartRate = beats.reduce(0, +) / Double(beats.count)
            return step
        }
    }

    // MARK: Words

    private static func words(steps: [RecordedStep], efforts: [RecordedStep], heartRates: [HeartRateSample])
        -> (headline: String, notes: [String], nextTime: String?) {
        let repeated = efforts[0].position.repeats > 1
        let judged = efforts.filter { $0.verdict != .none }
        let fast = judged.filter { $0.verdict == .tooFast }.count
        let slow = judged.filter { $0.verdict == .tooSlow }.count
        let good = judged.count - fast - slow

        // Repeats planned and finished. A block that was never reached is unknown here, and left out.
        var planned = 0, done = 0
        for block in Set(efforts.map(\.position.block)) {
            let own = efforts.filter { $0.position.block == block }
            planned += own[0].position.repeats
            // A repeat counts when each of its efforts was finished.
            done += Dictionary(grouping: own, by: \.position.rep).values.filter { $0.allSatisfy(\.completed) }.count
        }

        var notes: [String] = []
        var tips: [String] = []

        let headline: String
        if judged.isEmpty {
            headline = L10n.tr("%@ of %@ repeats done.", "\(done)", "\(planned)")
        } else if judged.count == 1 {
            headline = good == 1 ? L10n.tr("Right on pace.") : (fast == 1 ? L10n.tr("Faster than planned.") : L10n.tr("Slower than planned."))
        } else if good == judged.count {
            headline = L10n.tr("All %@ on pace.", "\(good)")
        } else {
            headline = L10n.tr("%@ of %@ on pace.", "\(good)", "\(judged.count)")
        }

        if repeated && done < planned {
            if !judged.isEmpty { notes.append(L10n.tr("You finished %@ of %@ repeats.", "\(done)", "\(planned)")) }
            tips.append(L10n.tr("If the last repeats were too much, start a little slower or plan one or two fewer. Finishing the set matters more than speed."))
        }

        // Strides and sprints are too short to hold against a target, but they can be compared.
        if judged.isEmpty, repeated {
            let finished = efforts.enumerated().filter { $0.element.completed && $0.element.pace != nil }
            let paces = finished.compactMap { $0.element.pace?.secondsPerKilometer }
            if let average = Pace(meters: finished.reduce(0) { $0 + $1.element.meters }, seconds: finished.reduce(0) { $0 + $1.element.seconds }),
               let best = finished.min(by: { ($0.element.pace?.secondsPerKilometer ?? 0) < ($1.element.pace?.secondsPerKilometer ?? 0) }), paces.count >= 2 {
                notes.append(L10n.tr("%@ per km on average, the fastest was number %@ at %@.", average.formatted,
                                     "\(best.element.position.rep)", best.element.pace?.formatted ?? ""))
                let half = paces.count / 2
                let early = mean(Array(paces.prefix(half))), late = mean(Array(paces.suffix(half)))
                // GPS is rough over so few meters, so only a clear change counts.
                if paces.count >= 4, late > 1.08 * early {
                    notes.append(L10n.tr("The later ones were slower."))
                    tips.append(L10n.tr("Take a longer break in between, so each one is as fast and relaxed as the first."))
                } else if paces.count >= 4, late < 0.92 * early {
                    notes.append(L10n.tr("They got faster as you went."))
                }
            }
        }

        // Compare like with like: only efforts that share the first one's target and length.
        let first = judged.first
        let series = judged.filter { $0.completed && $0.step.pace == first?.step.pace && $0.step.meters == first?.step.meters && $0.step.seconds == first?.step.seconds }
        let paces = series.compactMap { $0.pace?.secondsPerKilometer }
        if repeated, paces.count >= 3, let target = first?.step.pace {
            let half = paces.count / 2
            let early = mean(Array(paces.prefix(half))), late = mean(Array(paces.suffix(half)))
            let limit = max(8, 0.03 * early)
            let range = (paces.max() ?? 0) - (paces.min() ?? 0)
            let ends = (Pace(secondsPerKilometer: paces[0]).formatted, Pace(secondsPerKilometer: paces[paces.count - 1]).formatted)
            // A steady trend, not one odd repeat: the halves differ by a good part of the whole range.
            let trend = abs(late - early) >= 0.4 * range
            if trend, late - early >= limit, paces[paces.count - 1] > paces[0] {
                notes.append(L10n.tr("You slowed down along the way: %@ on the first, %@ on the last.", ends.0, ends.1))
                tips.append(L10n.tr("Run the first repeat at about %@, even if it feels too easy. The last one should be as fast as the first.", Pace(secondsPerKilometer: target.slow).formatted))
            } else if trend, early - late >= limit, paces[paces.count - 1] < paces[0] {
                notes.append(L10n.tr("You got faster along the way: %@ on the first, %@ on the last.", ends.0, ends.1))
            } else if range <= 8 {
                notes.append(L10n.tr("Very even: only %@ s per km between your fastest and slowest.", "\(Int(range.rounded()))"))
            } else if range >= max(15, 0.05 * early) {
                notes.append(L10n.tr("A bit uneven: between %@ and %@ per km.",
                                     Pace(secondsPerKilometer: paces.min() ?? 0).formatted, Pace(secondsPerKilometer: paces.max() ?? 0).formatted))
                tips.append(L10n.tr("Aim for the same pace every time: settle in over the first 200 m, then hold it."))
            }
        }

        let average = first.flatMap { effort -> String? in
            let same = judged.filter { $0.step.pace == effort.step.pace }
            return Pace(meters: same.reduce(0) { $0 + $1.meters }, seconds: same.reduce(0) { $0 + $1.seconds })?.formatted
        }
        // Only when all efforts share a target is there one average to compare with it.
        let oneTarget = judged.allSatisfy { $0.step.pace == first?.step.pace }
        if fast * 2 > judged.count, let target = first?.step.pace, let average {
            if oneTarget { notes.append(L10n.tr("%@ per km on average, faster than the %@ target.", average, target.formatted)) }
            tips.append(L10n.tr("Hold back to the target pace. Running faster does not train more here, it only takes longer to recover from."))
        } else if slow * 2 > judged.count, let target = first?.step.pace, let average {
            if oneTarget { notes.append(L10n.tr("%@ per km on average, slower than the %@ target.", average, target.formatted)) }
            tips.append(L10n.tr("Heat, hills or tired legs can explain it. Start at the slow end of the target, and only speed up if it feels controlled."))
        }

        if let drop = recoveryDrop(steps: steps, heartRates: heartRates), drop < 12 {
            notes.append(L10n.tr("Your heart rate dropped only %@ beats in the breaks.", "\(Int(max(0, drop).rounded()))"))
            tips.append(L10n.tr("Take the breaks really easy: walk the first half, then jog."))
        }

        if let warmup = steps.first(where: { $0.step.kind == .warmup }), warmup.verdict == .tooFast, let pace = warmup.pace, let target = warmup.step.pace {
            notes.append(L10n.tr("Your warm up at %@ was faster than the easy %@.", pace.formatted, target.formatted))
            tips.append(L10n.tr("Start the warm up slower, so your legs are fresh for the fast part."))
        }

        if tips.isEmpty, !judged.isEmpty, good * 2 >= judged.count {
            tips.append(L10n.tr("Well paced. Run it the same way next time."))
        }
        return (headline, notes, tips.first)
    }

    private static func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }

    /// How far the heart rate falls in the breaks, on average, over the second half of them.
    private static func recoveryDrop(steps: [RecordedStep], heartRates: [HeartRateSample]) -> Double? {
        var drops: [Double] = []
        for (effort, rest) in zip(steps, steps.dropFirst()) where effort.step.kind == .run && rest.step.kind == .recover && rest.seconds >= 45 {
            // The heart rate only catches up with a short stride during the break, so its drop says nothing.
            guard effort.seconds >= 40 else { continue }
            let high = heartRates.filter { $0.timestamp >= effort.start && $0.timestamp <= rest.end }.map(\.beatsPerMinute).max()
            let low = heartRates.filter { $0.timestamp >= rest.start && $0.timestamp <= rest.end.addingTimeInterval(10) }
            guard let high, low.count >= 3, let least = low.map(\.beatsPerMinute).min() else { continue }
            drops.append(high - least)
        }
        guard drops.count >= 2 else { return nil }
        return mean(Array(drops.suffix((drops.count + 1) / 2)))
    }

    // MARK: For the coach

    /// The facts as compact English text, for the language model.
    public var coachText: String {
        var parts: [String] = []
        for item in steps where item.step.kind != .recover {
            var text = item.step.label
            if item.position.repeats > 1 { text += " [\(item.position.rep)/\(item.position.repeats)]" }
            text += " \(Int(item.meters.rounded())) m at \(item.pace?.formatted ?? "?")"
            if let target = item.step.pace { text += " (target \(target.formatted))" }
            if let hr = item.averageHeartRate { text += ", HR \(Int(hr.rounded()))" }
            if !item.completed { text += ", not finished" }
            parts.append(text)
        }
        return parts.joined(separator: "; ")
    }
}

/// Finds a session's steps again in the GPS track of a run, for runs whose steps were not saved.
public enum SessionReplay {
    /// Walks the track through the steps the way the live guide does. Nil when the track does not
    /// look like this session, for example because steps were skipped.
    /// - Parameter measuredMeters: the distance Apple Health has for the run, which the Watch counted steps with.
    public static func steps(of planned: [WorkoutStep], in track: [TrackPoint], measuredMeters: Double, pauseGap: Double = 10) -> [RecordedStep]? {
        guard planned.count >= 2, let first = track.first else { return nil }
        // First pass: moving time and distance at every fix.
        var tracker = RunTracker()
        tracker.start(at: first.timestamp)
        var previous = first
        var samples: [(t: Double, m: Double, date: Date)] = []
        for point in track {
            if point.timestamp.timeIntervalSince(previous.timestamp) > pauseGap {
                tracker.pause(at: previous.timestamp)
                tracker.resume(at: point.timestamp)
            }
            if tracker.add(point) {
                previous = point
                samples.append((tracker.elapsed(at: point.timestamp), tracker.distanceMeters, point.timestamp))
            }
        }
        guard let last = samples.last, last.m >= 500 else { return nil }
        let scale = measuredMeters > 0 ? measuredMeters / last.m : 1
        guard scale > 0.9, scale < 1.1 else { return nil }

        var guide = SessionGuide(steps: planned)
        for sample in samples { guide.update(elapsed: sample.t, meters: sample.m * scale, at: sample.date) }
        guide.closeOut(elapsed: last.t, meters: last.m * scale, at: last.date)
        let steps = lineUp(guide.recorded, samples: samples.map { ($0.t, $0.m * scale, $0.date) })
        return looksRight(steps) && breaksLineUp(steps, samples: samples.map { ($0.date, $0.m) }) ? steps : nil
    }

    /// The Watch and the GPS track differ by a few meters, so a set of short timed parts after an
    /// easy stretch can start some seconds early or late here. That matters for a 20 second
    /// stride, so the whole set is moved to where the runner really was fast.
    static func lineUp(_ steps: [RecordedStep], samples: [(t: Double, m: Double, date: Date)], most: Int = 25) -> [RecordedStep] {
        let timed = steps.dropFirst()
        guard let last = samples.last, steps[0].step.meters != nil, timed.contains(where: { $0.position.repeats > 1 && $0.step.kind == .run }),
              timed.allSatisfy({ $0.step.seconds != nil }) else { return steps }
        // Never so far that a fast part could land on its neighbor.
        let shortest = timed.filter { $0.step.kind == .recover && $0.completed }.map(\.seconds).min() ?? 0
        let limit = min(most, Int(shortest / 2))
        guard limit > 0 else { return steps }

        let sample = { (t: Double) -> (m: Double, date: Date) in
            var low = 0, high = samples.count - 1
            guard t > samples[0].t else { return (samples[0].m, samples[0].date) }
            while low < high {
                let mid = (low + high + 1) / 2
                if samples[mid].t <= t { low = mid } else { high = mid - 1 }
            }
            guard low < samples.count - 1 else { return (last.m, last.date) }
            let a = samples[low], b = samples[low + 1]
            let share = b.t > a.t ? (t - a.t) / (b.t - a.t) : 0
            return (a.m + (b.m - a.m) * share, a.date.addingTimeInterval(b.date.timeIntervalSince(a.date) * share))
        }
        // Moving seconds at the end of every step.
        var ends: [Double] = []
        for step in steps { ends.append((ends.last ?? 0) + step.seconds) }
        let fastMeters = { (shift: Double) -> Double in
            steps.indices.dropFirst().filter { steps[$0].step.kind == .run && steps[$0].position.repeats > 1 }
                .reduce(0) { $0 + sample(ends[$1] + shift).m - sample(ends[$1 - 1] + shift).m }
        }
        // The smallest move wins a tie.
        let shifts = (-limit...limit).sorted { abs($0) < abs($1) }.map(Double.init)
        var best = 0.0, most = fastMeters(0)
        for shift in shifts {
            let meters = fastMeters(shift)
            if meters > most + 0.5 { best = shift; most = meters }
        }
        guard best != 0 else { return steps }

        return steps.indices.map { i in
            var step = steps[i]
            let from = i == 0 ? 0 : ends[i - 1] + best
            // The last part ends where the run ends, at the latest.
            let to = min(last.t, ends[i] + best)
            let a = sample(from), b = sample(to)
            step.seconds = max(0, to - from)
            step.meters = max(0, b.m - a.m)
            if i > 0 { step.start = a.date }
            step.end = b.date
            return step
        }
    }

    /// The faster parts must really have been faster than the easy ones. Otherwise the steps
    /// are out of line with the run, and any feedback on them would be wrong.
    static func looksRight(_ steps: [RecordedStep]) -> Bool {
        let efforts = SessionReview.efforts(in: steps)
        guard efforts.contains(where: \.completed) else { return false }
        var easy = steps.filter { $0.step.kind == .recover }
        if easy.isEmpty { easy = steps.filter { $0.step.kind == .warmup || $0.step.kind == .cooldown } }
        guard !easy.isEmpty else { return true }
        let speed = { (items: [RecordedStep]) -> Double in
            let seconds = items.reduce(0) { $0 + $1.seconds }
            return seconds > 0 ? items.reduce(0) { $0 + $1.meters } / seconds : 0
        }
        return speed(efforts) >= 1.05 * speed(easy)
    }

    /// The runner must have slowed down where each break begins. One miss is allowed in a long set.
    private static func breaksLineUp(_ steps: [RecordedStep], samples: [(date: Date, m: Double)]) -> Bool {
        let speed = { (from: Date, to: Date) -> Double? in
            guard let a = samples.last(where: { $0.date <= from }), let b = samples.last(where: { $0.date <= to }), b.date > a.date else { return nil }
            return (b.m - a.m) / b.date.timeIntervalSince(a.date)
        }
        var breaks = 0, missed = 0
        for (effort, rest) in zip(steps, steps.dropFirst()) where effort.step.kind == .run && rest.step.kind == .recover && effort.completed && rest.completed {
            guard let before = speed(effort.end.addingTimeInterval(-min(20, effort.seconds)), effort.end),
                  let after = speed(min(rest.start.addingTimeInterval(5), rest.end), min(rest.start.addingTimeInterval(25), rest.end)) else { continue }
            breaks += 1
            if before < 1.08 * after { missed += 1 }
        }
        return missed <= (breaks >= 8 ? 1 : 0)
    }
}
