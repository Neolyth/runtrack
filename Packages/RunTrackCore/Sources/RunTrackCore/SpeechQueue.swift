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

        public init(_ text: String, source: Source, added: Date, goodFor seconds: TimeInterval) {
            self.text = text
            self.source = source
            self.added = added
            expires = added.addingTimeInterval(seconds)
        }
    }

    public private(set) var waiting: [Line] = []

    public init() {}

    public var isEmpty: Bool { waiting.isEmpty }

    /// Adds lines that belong together. With `replacing`, what the same source still had waiting
    /// is dropped, as when a new step begins. Returns the dropped lines.
    @discardableResult
    public mutating func add(_ lines: [Line], replacing: Bool = false) -> [Line] {
        var dropped: [Line] = []
        if replacing, let source = lines.first?.source {
            dropped = waiting.filter { $0.source == source }
            waiting.removeAll { $0.source == source }
        }
        waiting += lines
        return dropped
    }

    /// Puts a line that could not be spoken back at the front. A line that broke off twice is given up.
    public mutating func putBack(_ line: Line) {
        guard line.breaks < 2 else { return }
        waiting.insert(line, at: 0)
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
