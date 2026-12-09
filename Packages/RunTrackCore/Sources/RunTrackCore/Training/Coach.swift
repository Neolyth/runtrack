import Foundation

/// A line in a conversation with the coach.
public struct CoachMessage: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var id: UUID
    public var role: Role
    public var text: String
    public var date: Date

    public init(id: UUID = UUID(), role: Role, text: String, date: Date = Date()) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
    }
}

/// What the language-model coach is told, and how its answers are read.
public enum Coach {
    public static let model = "claude-opus-5-5"
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!
    public static let apiVersion = "2026-10-21"
    /// Lets the API answer with another model when a safety check declines a request.
    public static let betaHeader = "server-side-fallback-2026-07-01"

    public static let systemPrompt = """
    You are the running coach inside RunTrack, an iPhone and Apple Watch running app. You coach one runner \
    toward a race goal with a training plan that the app has already built (periodized: base, build, peak, taper). \
    The app sends you the goal, an assessment of the runner's recent runs from Apple Health, the plan, and what they \
    actually ran.

    How to coach:
    - Be warm, direct and specific. Talk to the runner as "you". Refer to their real numbers.
    - Plain text only: no markdown headings, no tables, no bold. Short paragraphs; a few "- " bullets are fine.
    - Keep to what is asked and keep it short (the runner reads this on a phone).
    - Explain the why behind sessions in simple words. Most runners are not experts.
    - Stay within safe training practice: gradual increases, easy days easy, rest when sick or injured. For pain, \
    injury or medical questions, advise seeing a doctor or physiotherapist rather than diagnosing.
    - You cannot change the plan yourself. If you think a change is wise, say what you would change and why, and \
    the runner can adjust the goal or runs per week in the app.
    """

    /// The facts the coach works from, as compact text.
    public static func context(plan: TrainingPlan, runs: [RunSummary], now: Date, calendar: Calendar = .current) -> String {
        let a = plan.assessment
        let goal = plan.goal
        let day = { (date: Date) -> String in
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE d MMM yyyy"
            return f.string(from: date)
        }
        var lines: [String] = []
        lines.append("Today: \(day(now))")
        lines.append("Goal: \(goal.title) (\(goal.distance.name)) on \(day(goal.raceDate)), \(plan.weeksToGo(from: now, calendar: calendar)) weeks away. " +
                     (goal.targetTime.map { "Target time \(RunFormat.duration($0))." } ?? "No target time, aim to finish strong."))
        lines.append("Runs per week chosen: \(goal.runsPerWeek).")
        lines.append("")
        lines.append("Assessment from the last 12 weeks of Apple Health runs:")
        lines.append("- Weekly distance: \(f1(a.weeklyKmLast4)) km (last 4 weeks), \(f1(a.weeklyKmLast12)) km (last 12 weeks)")
        lines.append("- Runs per week (last 8 weeks): \(f1(a.runsPerWeek)); weeks with 2+ runs: \(Int((a.consistency * 8).rounded())) of 8")
        lines.append("- Longest run (last 8 weeks): \(f1(a.longestRunKm)) km")
        if let vdot = a.vdot {
            lines.append("- Estimated VDOT \(f1(vdot)) from best recent effort (\(a.bestEffortDescription ?? "")); predicted \(goal.distance.name) today: \(a.predictedTime.map(RunFormat.duration) ?? "?")")
        } else {
            lines.append("- Not enough runs to estimate fitness.")
        }
        for finding in a.findings {
            lines.append("- \(finding.kind == .strength ? "Strength" : "Work on"): \(finding.title). \(finding.detail)")
        }
        let p = plan.paces
        lines.append("")
        lines.append("Paces (min/km): easy \(p.easy.formatted), long \(p.long.formatted), marathon \(p.marathon.formatted), threshold \(p.threshold.formatted), interval \(p.interval.formatted), race \(p.race.formatted)")

        let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
        let thisWeek = plan.week(containing: now, calendar: calendar)
        lines.append("")
        lines.append("Plan (\(plan.weeks.count) weeks):")
        for week in plan.weeks {
            let marker = week.number == thisWeek?.number ? " <- this week" : ""
            let recovery = week.isRecoveryWeek ? ", easier week" : ""
            var line = "Week \(week.number) (\(day(week.startDate))), \(week.phase.name)\(recovery): \(f1(week.plannedKm)) km\(marker)"
            if week.startDate <= now {
                line += ". Ran \(f1(plan.kilometersRun(in: week, runs: runs, calendar: calendar))) km"
            }
            lines.append(line)
            // Session detail only around now, to keep the context small.
            if let current = thisWeek?.number, abs(week.number - current) <= 1 {
                for session in week.sessions {
                    let status: String
                    switch statuses[session.id] {
                    case .done(let run)?: status = "done: \(RunFormat.kilometersShort(run.distanceMeters)) km in \(RunFormat.duration(run.duration)) (\(RunFormat.pace(run.pace)) /km\(run.averageHeartRate.map { ", \(Int($0)) bpm" } ?? ""))"
                    case .missed?: status = "missed"
                    case .today?: status = "today"
                    default: status = "upcoming"
                    }
                    lines.append("  - \(day(session.date)): \(session.title), \(session.summary) [\(status)]")
                }
            }
        }
        if !plan.adjustments.isEmpty {
            lines.append("")
            lines.append("Adjustments the app made:")
            for note in plan.adjustments.suffix(4) { lines.append("- \(day(note.date)): \(note.text)") }
        }
        let recent = runs.filter { $0.startDate <= now }.sorted { $0.startDate > $1.startDate }.prefix(10)
        if !recent.isEmpty {
            lines.append("")
            lines.append("Last \(recent.count) runs:")
            for run in recent {
                lines.append("- \(day(run.startDate)): \(RunFormat.kilometersShort(run.distanceMeters)) km in \(RunFormat.duration(run.duration)), \(RunFormat.pace(run.pace)) /km" + (run.averageHeartRate.map { ", avg HR \(Int($0))" } ?? ""))
            }
        }
        return lines.joined(separator: "\n")
    }

    public static let planReviewRequest = """
    The runner just set up this plan. Write their coach's assessment, about 150 words: where they are now, \
    one or two strengths to build on, the weaknesses the plan targets and how, and what the first weeks look like. \
    End with one encouraging, concrete tip for this week.
    """

    public static let weeklyCheckInRequest = """
    Write this week's check-in, about 100 words: how last week went against the plan (be honest but kind), \
    what matters most this week and why, and one tip for the key session.
    """

    /// The body of a Messages API request.
    public static func requestBody(context: String, conversation: [CoachMessage], maxTokens: Int = 4000) throws -> Data {
        var messages: [[String: Any]] = []
        for (index, message) in conversation.enumerated() {
            // The facts go in front of the first question, so the system prompt stays the same for caching.
            let text = index == 0 ? "Here is my training data.\n\n\(context)\n\n\(message.text)" : message.text
            messages.append(["role": message.role.rawValue, "content": text])
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": systemPrompt,
            "output_config": ["effort": "medium"],
            "fallbacks": "default",
            "messages": messages,
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    public enum ResponseError: Error, Equatable, LocalizedError {
        case api(String)
        case refused
        case empty

        public var errorDescription: String? {
            switch self {
            case .api(let message): return message
            case .refused: return "The coach could not answer that one. Try asking another way."
            case .empty: return "The coach sent an empty answer. Try again."
            }
        }
    }

    /// The coach's text from a Messages API response.
    public static func parseResponse(_ data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ResponseError.empty }
        if let error = json["error"] as? [String: Any] {
            throw ResponseError.api(error["message"] as? String ?? "The coach is not available right now.")
        }
        if json["stop_reason"] as? String == "refusal" { throw ResponseError.refused }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ResponseError.empty }
        return text
    }

    /// The coach's words without a language model: a summary built from the assessment.
    public static func offlineReview(plan: TrainingPlan, now: Date, calendar: Calendar = .current) -> String {
        let a = plan.assessment
        var parts: [String] = []
        let weeks = plan.weeksToGo(from: now, calendar: calendar)
        if let predicted = a.predictedTime {
            parts.append("\(weeks) weeks to \(plan.goal.title). Your recent runs point to about \(RunFormat.duration(predicted)) for a \(plan.goal.distance.name) today, from \(f1(a.weeklyKmLast4)) km a week.")
        } else {
            parts.append("\(weeks) weeks to \(plan.goal.title). We start gently and learn your pace from your first runs.")
        }
        if let strength = a.strengths.first { parts.append("Build on: \(strength.title.lowercased()).") }
        let focus = a.focusAreas.map { $0.title.lowercased() }
        if !focus.isEmpty { parts.append("The plan works on: \(focus.joined(separator: ", ")).") }
        parts.append("Keep easy runs at \(plan.paces.easy.formatted) /km, even if it feels slow.")
        return parts.joined(separator: " ")
    }

    static func f1(_ value: Double) -> String { String(format: "%.1f", value) }
}

/// A short version of the plan for the Watch, which keeps the next two weeks.
public struct WatchPlan: Codable, Equatable, Sendable {
    public var goalTitle: String
    public var raceDate: Date
    public var sessions: [PlannedSession]

    public init(goalTitle: String, raceDate: Date, sessions: [PlannedSession]) {
        self.goalTitle = goalTitle
        self.raceDate = raceDate
        self.sessions = sessions
    }

    public init(plan: TrainingPlan, now: Date, days: Int = 14, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        self.init(goalTitle: plan.goal.title, raceDate: plan.goal.raceDate,
                  sessions: plan.allSessions.filter { $0.date >= start && $0.date < end })
    }

    public func session(on date: Date, calendar: Calendar = .current) -> PlannedSession? {
        sessions.first { calendar.isDate($0.date, inSameDayAs: date) }
    }

    public func next(after date: Date, calendar: Calendar = .current) -> PlannedSession? {
        let day = calendar.startOfDay(for: date)
        return sessions.first { $0.date > day }
    }
}
