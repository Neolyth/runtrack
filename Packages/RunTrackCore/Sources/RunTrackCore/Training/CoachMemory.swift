import Foundation

/// Something about the runner that no run can tell: a cold, a holiday, a sore knee, what they like.
/// The coach notes it from the chat, or the runner writes it down, and it stays until it is deleted.
public struct CoachNote: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case illness, injury, pause, strain, conditions, preference, fact

        public var name: String {
            switch self {
            case .illness: return L10n.tr("Illness")
            case .injury: return L10n.tr("Injury or pain")
            case .pause: return L10n.tr("Holiday or break")
            case .strain: return L10n.tr("Stress or little sleep")
            case .conditions: return L10n.tr("Heat, altitude or terrain")
            case .preference: return L10n.tr("What you like")
            case .fact: return L10n.tr("Good to know")
            }
        }

        public var symbol: String {
            switch self {
            case .illness: return "thermometer.medium"
            case .injury: return "bandage.fill"
            case .pause: return "beach.umbrella.fill"
            case .strain: return "moon.zzz.fill"
            case .conditions: return "thermometer.sun.fill"
            case .preference: return "heart.fill"
            case .fact: return "info.circle.fill"
            }
        }

        /// Days a note without an end explains runs for. Nil for what has nothing to do with form.
        var openDays: Double? {
            switch self {
            case .illness, .pause: return 14
            case .strain, .conditions: return 28
            case .injury: return 42
            case .preference, .fact: return nil
            }
        }

        /// Can make runs slower, shorter or fewer.
        public var affectsForm: Bool { openDays != nil }
    }

    public var id: UUID
    public var kind: Kind
    public var text: String
    /// The first day, and the last one. Without a last day it goes on.
    public var from: Date?
    public var until: Date?
    public var notedAt: Date

    public init(id: UUID = UUID(), kind: Kind, text: String, from: Date? = nil, until: Date? = nil, notedAt: Date) {
        self.id = id
        self.kind = kind
        self.text = text
        self.from = from
        self.until = until
        self.notedAt = notedAt
    }

    /// When the note explains runs. Nil when it has nothing to do with form.
    func effect(calendar: Calendar) -> DateInterval? {
        guard let openDays = kind.openDays else { return nil }
        let start = calendar.startOfDay(for: from ?? until ?? notedAt)
        let end = until.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
            ?? start.addingTimeInterval(openDays * 86_400)
        return DateInterval(start: start, end: max(start, end))
    }

    /// "12 December to 18 December", "since 12 December". Nil without dates.
    public func dateText(calendar: Calendar = .current) -> String? {
        let day = { (date: Date) in ProgressReport.dayText(date, calendar: calendar) }
        switch (from, until) {
        case (let from?, let until?): return calendar.isDate(from, inSameDayAs: until) ? day(from) : L10n.tr("%@ to %@", day(from), day(until))
        case (let from?, nil): return L10n.tr("since %@", day(from))
        case (nil, let until?): return L10n.tr("until %@", day(until))
        case (nil, nil): return nil
        }
    }

    /// "Cold (12 December to 18 December)".
    public func sentencePart(calendar: Calendar = .current) -> String {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: ". \n"))
        return dateText(calendar: calendar).map { "\(text) (\($0))" } ?? text
    }
}

extension CoachKnowledge {
    /// What the runner told the coach that can explain runs in a stretch of time, latest first.
    public func circumstances(from start: Date, to end: Date) -> [CoachNote] {
        notes.compactMap { note in note.effect(calendar: calendar).map { (note, $0) } }
            .filter { $0.1.start <= end && $0.1.end > start }
            .sorted { $0.1.start > $1.1.start }
            .map(\.0)
    }

    /// The runner was ill or hurt on this day.
    public func wasUnwell(at date: Date) -> Bool {
        circumstances(from: date, to: date).contains { $0.kind == .illness || $0.kind == .injury }
    }

    /// "Your coach knows a likely reason: Cold (12 December to 18 December)."
    public func reason(from start: Date, to end: Date) -> String? {
        let found = circumstances(from: start, to: end).prefix(2).map { $0.sentencePart(calendar: calendar) }
        return found.isEmpty ? nil : L10n.tr("Your coach knows a likely reason: %@.", found.joined(separator: ", "))
    }

    /// What the coach knows from the plan and the runs, for the runner to read.
    public var facts: [String] {
        var list: [String] = []
        if let week = currentWeek {
            list.append(L10n.tr("You are in week %@ of your plan, phase: %@. %@", "\(week.number)", week.phase.name, week.phase.purpose))
        }
        if let stretch = easyStretch {
            list.append(L10n.tr("%@ of your last %@ planned runs were meant to be easy or long, so slower paces are intended.", "\(stretch.easy)", "\(stretch.all)"))
        }
        if let next = nextFastSession {
            list.append(L10n.tr("The next faster session in your plan: %@ on %@.", next.title, ProgressReport.dayText(next.date, calendar: calendar)))
        }
        return list
    }
}

// MARK: Noting things from the chat

extension Coach {
    /// An answer in the chat, with what the coach wants to keep.
    public struct ChatReply: Equatable, Sendable {
        public var answer: String
        /// The notes after the answer.
        public var notes: [CoachNote]
        /// What was added or changed.
        public var noted: [CoachNote]
    }

    /// The notes as the coach reads them. The numbers let it change or delete one.
    static func memoryLines(_ notes: [CoachNote], calendar: Calendar) -> [String] {
        guard !notes.isEmpty else { return [] }
        let format = dayFormat(calendar)
        return ["", "What the runner told you (your notes, by number):"] + notes.enumerated().map { index, note in
            let from = note.from.map { " from \(format.string(from: $0))" } ?? ""
            let until = note.until.map { " until \(format.string(from: $0))" } ?? (note.kind.affectsForm ? ", no end known" : "")
            return "\(index + 1). [\(note.kind.rawValue)\(from)\(until)] \(note.text) (noted \(format.string(from: note.notedAt)))"
        }
    }

    public static let chatInstructions = """
    Answer my last message in `answer`. In `remember`, note what I told you in this conversation that will matter for judging \
    or planning my runs later and is not in your notes yet: illness, injury or pain, holidays and breaks, stress or poor sleep, \
    heat, altitude or hilly places, what I like or dislike, and other lasting facts. Only note what I said myself, never guesses, \
    your own advice, or anything the app already shows (runs, paces, plan). Usually there is nothing to note: leave it empty. \
    `text` is a few words without dates, in the language I write in, such as "Cold". `from` and `until` are days as yyyy-mm-dd, worked \
    out from today's date, or empty when I did not say. When something you noted has changed or ended, put its number in `replaces` and \
    give the whole note again; otherwise 0. In `forget`, list the numbers of notes I asked you to delete or that were wrong. \
    When you note something, mention it in the answer in a few words.
    """

    public static let chatSchema: [String: Any] = {
        let note: [String: Any] = [
            "type": "object",
            "properties": [
                "kind": ["type": "string", "enum": CoachNote.Kind.allCases.map(\.rawValue),
                         "description": "pause is a holiday or break from running, strain is stress or little sleep, conditions is heat, altitude or terrain"],
                "text": ["type": "string"],
                "from": ["type": "string", "description": "yyyy-mm-dd, or empty"],
                "until": ["type": "string", "description": "Last day, yyyy-mm-dd, or empty when it goes on or is unknown"],
                "replaces": ["type": "integer", "description": "Number of the note this replaces, or 0"],
            ],
            "required": ["kind", "text", "from", "until", "replaces"],
            "additionalProperties": false,
        ]
        return [
            "type": "object",
            "properties": [
                "answer": ["type": "string", "description": "The answer to the runner, plain text"],
                "remember": ["type": "array", "items": note],
                "forget": ["type": "array", "items": ["type": "integer"]],
            ],
            "required": ["answer", "remember", "forget"],
            "additionalProperties": false,
        ]
    }()

    /// Reads a chat answer and applies its changes to `notes`, the list the coach was sent.
    public static func parseChat(_ text: String, notes: [CoachNote], now: Date, calendar: Calendar = .current) throws -> ChatReply {
        struct Reply: Decodable {
            struct Note: Decodable {
                var kind: String, text: String, from: String, until: String, replaces: Int
            }
            var answer: String
            var remember: [Note]
            var forget: [Int]
        }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let reply = try? JSONDecoder().decode(Reply.self, from: Data(text[start...end].utf8)) else {
            // Plain words are still an answer. Broken JSON is not.
            let plain = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !plain.isEmpty, !plain.hasPrefix("{"), !plain.hasPrefix("```") else { throw ResponseError.empty }
            return ChatReply(answer: plain, notes: notes, noted: [])
        }
        let answer = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { throw ResponseError.empty }

        let format = dayFormat(calendar)
        var result = notes, noted: [CoachNote] = []
        for item in reply.remember {
            let words = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { continue }
            var note = CoachNote(kind: CoachNote.Kind(rawValue: item.kind) ?? .fact, text: words,
                                 from: format.date(from: item.from), until: format.date(from: item.until), notedAt: now)
            if let from = note.from, let until = note.until, until < from { note.until = nil }
            if notes.indices.contains(item.replaces - 1), let index = result.firstIndex(where: { $0.id == notes[item.replaces - 1].id }) {
                note.id = result[index].id
                note.notedAt = result[index].notedAt
                guard note != result[index] else { continue }
                result[index] = note
            } else {
                guard !result.contains(where: { $0.kind == note.kind && $0.text == note.text && $0.from == note.from && $0.until == note.until }) else { continue }
                result.append(note)
            }
            noted.append(note)
        }
        let forgotten = Set(reply.forget.filter { notes.indices.contains($0 - 1) }.map { notes[$0 - 1].id })
        result.removeAll { forgotten.contains($0.id) }
        noted.removeAll { forgotten.contains($0.id) }
        return ChatReply(answer: answer, notes: result, noted: noted)
    }

    private static func dayFormat(_ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }
}
