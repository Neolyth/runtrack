import Foundation

/// Sentences waiting to be spoken. Each is only worth hearing for a while, so when speech was
/// held up (a call, earbuds reconnecting) the runner hears what still counts and not a backlog.
public struct SpeechQueue: Sendable {
    public enum Source: Sendable { case coach, route }

    public struct Line: Equatable, Sendable {
        public var text: String
        public var source: Source
        public var added: Date
        public var expires: Date
        /// How often speaking this line broke off after it had begun.
        public var breaks = 0
        /// Has to be heard right now, as "turn left now" does. It cuts short anything less pressing.
        public var urgent: Bool

        /// Urgent lines go first, then directions, then the coach.
        fileprivate var rank: Int { urgent ? 2 : source == .route ? 1 : 0 }

        public init(_ text: String, source: Source, added: Date, goodFor seconds: TimeInterval, urgent: Bool = false) {
            self.text = text
            self.source = source
            self.added = added
            self.urgent = urgent
            expires = added.addingTimeInterval(seconds)
        }
    }

    public private(set) var waiting: [Line] = []

    public init() {}

    public var isEmpty: Bool { waiting.isEmpty }

    /// Adds lines that belong together, behind what matters as much and ahead of what matters less. With `replacing`, what the same source still had waiting
    /// is dropped, as when a new step begins. Returns the dropped lines.
    @discardableResult
    public mutating func add(_ lines: [Line], replacing: Bool = false) -> [Line] {
        var dropped: [Line] = []
        if replacing, let source = lines.first?.source {
            dropped = waiting.filter { $0.source == source }
            waiting.removeAll { $0.source == source }
        }
        for line in lines {
            waiting.insert(line, at: waiting.firstIndex { $0.rank < line.rank } ?? waiting.endIndex)
        }
        return dropped
    }

    /// Whether something waiting is too pressing to let this line finish.
    public func interrupts(_ current: Line) -> Bool {
        !current.urgent && waiting.contains { $0.urgent }
    }

    /// Puts a line that could not be spoken back, ahead of others that matter as much. A line that broke off twice is given up.
    public mutating func putBack(_ line: Line) {
        guard line.breaks < 2 else { return }
        waiting.insert(line, at: waiting.firstIndex { $0.rank <= line.rank } ?? waiting.endIndex)
    }

    /// Takes the next line still worth saying, and says which ones had become too old.
    public mutating func next(at now: Date) -> (line: Line?, expired: [Line]) {
        let expired = waiting.filter { $0.expires <= now }
        waiting.removeAll { $0.expires <= now }
        return (waiting.isEmpty ? nil : waiting.removeFirst(), expired)
    }

    public mutating func clear() { waiting = [] }
}

extension GuidanceCue {
    /// Whether the runner has to hear it at once, even in the middle of another sentence.
    public var isUrgent: Bool {
        switch self {
        case .now, .wrongWay: return true
        default: return false
        }
    }

    /// For how many seconds the cue is still true. "Turn left now" is wrong a moment later.
    public var goodFor: TimeInterval {
        switch self {
        case .now: return 6
        case .upcoming, .approach, .offRoute, .wrongWay, .backOnRoute: return 15
        case .started, .routeDirection: return 45
        default: return 30
        }
    }
}
