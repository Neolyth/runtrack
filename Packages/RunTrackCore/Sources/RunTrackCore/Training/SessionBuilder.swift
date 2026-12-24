import Foundation

/// The pace a step is run at, named after the runner's training paces.
public enum PaceZone: String, Codable, CaseIterable, Sendable, Identifiable {
    case none, easy, long, marathon, threshold, interval, repetition, race

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: return L10n.tr("No target")
        case .easy: return L10n.tr("Easy")
        case .long: return L10n.tr("Long run")
        case .marathon: return L10n.tr("Marathon")
        case .threshold: return L10n.tr("Threshold")
        case .interval: return L10n.tr("Interval")
        case .repetition: return L10n.tr("Fast repeat")
        case .race: return L10n.tr("Race pace")
        }
    }

    public func range(in paces: TrainingPaces) -> PaceRange? {
        switch self {
        case .none: return nil
        case .easy: return paces.easy
        case .long: return paces.long
        case .marathon: return paces.marathon
        case .threshold: return paces.threshold
        case .interval: return paces.interval
        case .repetition: return paces.repetition
        case .race: return paces.race
        }
    }

    /// The zone a pace range belongs to, or nil when it is a pace of its own.
    public static func matching(_ range: PaceRange?, in paces: TrainingPaces) -> PaceZone? {
        guard let range else { return PaceZone.none }
        return allCases.first { $0 != .none && $0.range(in: paces) == range }
    }
}

/// Steps that are run once, or a group of steps run several times
/// (like "3 × 1 km fast, 60 s easy").
public struct StepBlock: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var repeats: Int
    /// The steps of one repetition.
    public var steps: [WorkoutStep]
    /// Leave out the recovery after the last repetition (the cool down follows).
    public var skipLastRecovery: Bool

    public init(id: UUID = UUID(), repeats: Int = 1, steps: [WorkoutStep], skipLastRecovery: Bool = true) {
        self.id = id
        self.repeats = max(1, repeats)
        self.steps = steps
        self.skipLastRecovery = skipLastRecovery
    }
}

/// Turns blocks into the flat list of steps a session is run from, and back, so a session
/// can be edited by the runner or rewritten by the coach.
public enum SessionBuilder {
    /// The steps to run, in order, with "Rep 2 of 3" labels for repeated work.
    public static func expand(_ blocks: [StepBlock]) -> [WorkoutStep] {
        var steps: [WorkoutStep] = []
        for block in blocks {
            let n = block.repeats
            let runCount = block.steps.filter { $0.kind == .run }.count
            for rep in 1...n {
                var one = block.steps
                if rep == n && n > 1 && block.skipLastRecovery {
                    while one.last?.kind == .recover { one.removeLast() }
                }
                for var step in one {
                    if n > 1 && step.kind == .run {
                        step.label = runCount == 1
                            ? L10n.tr("Rep %@ of %@", "\(rep)", "\(n)")
                            : "\(baseLabel(step.label)) \(rep)/\(n)"
                    }
                    step.id = steps.count
                    steps.append(step)
                }
            }
        }
        return steps
    }

    /// Finds repeated groups in a list of steps.
    public static func blocks(from steps: [WorkoutStep]) -> [StepBlock] {
        var blocks: [StepBlock] = []
        var singles: [WorkoutStep] = []
        func flush() {
            if !singles.isEmpty { blocks.append(StepBlock(steps: singles)) }
            singles = []
        }
        var i = 0
        while i < steps.count {
            var best: (length: Int, repeats: Int, covered: Int, partial: Bool)?
            for length in 1...min(6, steps.count - i) {
                let pattern = Array(steps[i..<(i + length)])
                guard pattern.contains(where: { $0.kind == .run }) else { continue }
                var repeats = 1
                var j = i + length
                while j + length <= steps.count, same(Array(steps[j..<(j + length)]), pattern) {
                    repeats += 1
                    j += length
                }
                var partial = false
                var trimmed = pattern
                while trimmed.last?.kind == .recover { trimmed.removeLast() }
                if trimmed.count < length, !trimmed.isEmpty, j + trimmed.count <= steps.count,
                   same(Array(steps[j..<(j + trimmed.count)]), trimmed) {
                    repeats += 1
                    j += trimmed.count
                    partial = true
                }
                if repeats >= 2, j - i > (best?.covered ?? 0) {
                    best = (length, repeats, j - i, partial)
                }
            }
            if let best {
                flush()
                var pattern = Array(steps[i..<(i + best.length)])
                for k in pattern.indices where pattern[k].kind == .run { pattern[k].label = baseLabel(pattern[k].label) }
                blocks.append(StepBlock(repeats: best.repeats, steps: pattern, skipLastRecovery: best.partial))
                i += best.covered
            } else {
                singles.append(steps[i])
                i += 1
            }
        }
        flush()
        return blocks
    }

    /// Planned distance of the steps. Timed steps count at their target pace, recoveries as a slow jog.
    public static func distanceKm(of steps: [WorkoutStep], paces: TrainingPaces) -> Double {
        var meters = 0.0
        for step in steps {
            if let m = step.meters {
                meters += m
            } else if let s = step.seconds {
                let pace = step.pace.map { ($0.fast + $0.slow) / 2 } ?? (paces.easy.slow + 60)
                meters += s / pace * 1000
            }
        }
        return (meters / 100).rounded() / 10
    }

    /// One line for the session, like "Warm up 2 km, 3 × (1 km at 4:50–5:00, 1:00 recovery), Cool down 1.5 km".
    public static func summary(of blocks: [StepBlock]) -> String {
        var parts: [String] = []
        for block in blocks {
            let texts = block.steps.map { describe($0, inRepeat: block.repeats > 1) }
            if block.repeats > 1 {
                parts.append("\(block.repeats) × (\(texts.joined(separator: ", ")))")
            } else {
                parts += texts
            }
        }
        return parts.joined(separator: ", ")
    }

    /// The session with new steps: distance and summary follow, and it is marked as changed.
    public static func apply(_ blocks: [StepBlock], to session: PlannedSession, paces: TrainingPaces, title: String? = nil) -> PlannedSession {
        var session = session
        session.steps = expand(blocks)
        session.distanceKm = distanceKm(of: session.steps, paces: paces)
        session.summary = summary(of: blocks)
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty { session.title = title }
        session.isCustom = true
        return session
    }

    static func describe(_ step: WorkoutStep, inRepeat: Bool) -> String {
        let length = step.lengthText
        switch step.kind {
        case .recover:
            return L10n.tr("%@ recovery", length)
        case .run:
            let lead = inRepeat ? length : "\(step.label) \(length)"
            return step.pace.map { L10n.tr("%@ at %@", lead, $0.formatted) } ?? lead
        case .warmup, .cooldown:
            return "\(step.label) \(length)"
        }
    }

    static func same(_ a: [WorkoutStep], _ b: [WorkoutStep]) -> Bool {
        guard a.count == b.count else { return false }
        return zip(a, b).allSatisfy { $0.kind == $1.kind && $0.meters == $1.meters && $0.seconds == $1.seconds && $0.pace == $1.pace }
    }

    /// "Rep 2 of 3", "Stride 2 of 6" and "Fast 2/3" become the label of the step itself.
    /// A plan keeps the language it was made in, so both languages are recognized.
    static func baseLabel(_ label: String) -> String {
        var label = label
        if let range = label.range(of: #"\s+\d+/\d+$"#, options: .regularExpression) { label.removeSubrange(range) }
        if let range = label.range(of: #"\s+\d+\s+(of|von)\s+\d+$"#, options: .regularExpression) {
            label.removeSubrange(range)
            if label == "Rep" || label == "Wdh." { return L10n.tr("Fast") }
        }
        return label
    }
}
