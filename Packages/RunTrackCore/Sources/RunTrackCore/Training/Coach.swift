import Foundation

/// A line in a conversation with the coach.
public struct CoachMessage: Codable, Equatable, Sendable, Identifiable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public var id: UUID
    public var role: Role
    public var text: String
    public var date: Date
    /// What the coach noted with this answer. Optional, so chats saved before still load.
    public var noted: [String]?

    public init(id: UUID = UUID(), role: Role, text: String, date: Date = Date(), noted: [String]? = nil) {
        self.noted = noted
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
    - Judge every run against what the plan asked for on that day. Runs planned as easy or long are meant to be slow: \
    a slower average pace in a phase of easy running is the plan working, never a sign of lost fitness. Only a race or a \
    hard run without a pace limit says something about speed.
    - The context lists what the runner told you before, with dates. Use it as the reason for slow, short or missing \
    runs in that time, and when you suggest anything. Do not ask again for what is there, and do not invent reasons that are not.
    - Stay within safe training practice: gradual increases, easy days easy, rest when sick or injured. For pain, \
    injury or medical questions, advise seeing a doctor or physiotherapist rather than diagnosing.
    - Fueling: runs under an hour need nothing on the way. Longer runs: a gel or a few gulps of sports drink at \
    about 40 minutes, then every 30 minutes, always with water; the app reminds the runner during the run. Advise \
    practising gels on long training runs before race day. Sessions that need fuel list it in the context.
    - You cannot change the plan yourself. If you think a change is wise, say what you would change and why, and \
    the runner can adjust the goal or runs per week in the app.
    """

    /// The facts the coach works from, as compact text.
    public static func context(plan: TrainingPlan?, notes: [CoachNote] = [], runs: [RunSummary], now: Date, calendar: Calendar = .current) -> String {
        guard let plan else {
            let today = DateFormatter()
            today.timeZone = calendar.timeZone
            today.locale = Locale(identifier: "en_US_POSIX")
            today.dateFormat = "EEE d MMM yyyy"
            return (["Today: \(today.string(from: now))", "The runner has no training plan right now."] + memoryLines(notes, calendar: calendar)).joined(separator: "\n")
        }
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
            lines.append("- Estimated VDOT \(f1(vdot)) from \(a.bestEffortDescription ?? "best recent effort"); predicted \(goal.distance.name) today: \(a.predictedTime.map(RunFormat.duration) ?? "?")")
        } else {
            lines.append("- Not enough runs to estimate fitness.")
        }
        for finding in a.findings {
            lines.append("- \(finding.kind == .strength ? "Strength" : "Work on"): \(finding.title). \(finding.detail)")
        }
        lines += memoryLines(notes, calendar: calendar)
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
                    let fuel = FuelPlan(session: session)
                    let fuelNote = fuel.needsFuel ? ", fuel at \(fuel.times.map { "\(Int($0))" }.joined(separator: "/")) min" : ""
                    lines.append("  - \(day(session.date)): \(session.title), \(session.summary)\(fuelNote) [\(status)]")
                }
            }
        }
        if !plan.adjustments.isEmpty {
            lines.append("")
            lines.append("Adjustments the app made:")
            for note in plan.adjustments.suffix(4) { lines.append("- \(day(note.date)): \(note.text)") }
        }
        let knowledge = CoachKnowledge(plan: plan, notes: notes, runs: runs, now: now, calendar: calendar)
        if let stretch = knowledge.easyStretch {
            lines.append("")
            lines.append("Of the \(stretch.all) planned runs done in the last 4 weeks, \(stretch.easy) were meant to be easy or long, so slower paces are intended." +
                         (knowledge.nextFastSession.map { " Next faster session: \($0.title) on \(day($0.date))." } ?? ""))
        }
        let recent = runs.filter { $0.startDate <= now }.sorted { $0.startDate > $1.startDate }.prefix(10)
        if !recent.isEmpty {
            lines.append("")
            lines.append("Last \(recent.count) runs:")
            for run in recent {
                lines.append("- \(day(run.startDate)): \(RunFormat.kilometersShort(run.distanceMeters)) km in \(RunFormat.duration(run.duration)), \(RunFormat.pace(run.pace)) /km" + (run.averageHeartRate.map { ", avg HR \(Int($0))" } ?? "")
                             + " [" + (knowledge.session(for: run.id).map { "planned: \($0.title)" } ?? "not planned") + "]")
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
    /// `replyLanguage` is the language name the runner reads, such as "German"; `schema`
    /// asks for JSON matching it instead of prose.
    public static func requestBody(context: String, conversation: [CoachMessage], maxTokens: Int = 4000,
                                   replyLanguage: String? = nil, schema: [String: Any]? = nil) throws -> Data {
        var messages: [[String: Any]] = []
        for (index, message) in conversation.enumerated() {
            // The facts go in front of the first question, so the system prompt stays the same for caching.
            var text = index == 0 ? "Here is my training data.\n\n\(context)\n\n\(message.text)" : message.text
            if index == conversation.count - 1, message.role == .user, let language = replyLanguage, !language.hasPrefix("English") {
                text += "\n\n(Please answer in \(language).)"
            }
            messages.append(["role": message.role.rawValue, "content": text])
        }
        var outputConfig: [String: Any] = ["effort": "medium"]
        if let schema {
            outputConfig["format"] = ["type": "json_schema", "schema": schema]
        }
        let body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "system": systemPrompt,
            "output_config": outputConfig,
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
            case .refused: return L10n.tr("The coach could not answer that one. Try asking another way.")
            case .empty: return L10n.tr("The coach sent an empty answer. Try again.")
            }
        }
    }

    /// The coach's text from a Messages API response.
    public static func parseResponse(_ data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ResponseError.empty }
        if let error = json["error"] as? [String: Any] {
            throw ResponseError.api(error["message"] as? String ?? L10n.tr("The coach is not available right now."))
        }
        if json["stop_reason"] as? String == "refusal" { throw ResponseError.refused }
        let blocks = json["content"] as? [[String: Any]] ?? []
        let text = blocks.filter { $0["type"] as? String == "text" }.compactMap { $0["text"] as? String }.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw ResponseError.empty }
        return text
    }

    // MARK: Checking the data before a plan

    /// Every run of the last 12 weeks with its app and times, and the copies already merged,
    /// so the coach can spot what the numbers alone hide.
    public static func dataContext(runs: [RunSummary], duplicates: [DuplicateGroup], goal: TrainingGoal,
                                   assessment: FitnessAssessment, notes: [CoachNote] = [], now: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE d MMM HH:mm"
        let recent = runs.filter { now.timeIntervalSince($0.startDate) < 84 * 86_400 && $0.startDate <= now }.sorted { $0.startDate < $1.startDate }
        var lines: [String] = []
        lines.append("Goal: \(goal.distance.name) on \(f.string(from: goal.raceDate))" + (goal.targetTime.map { ", target \(RunFormat.duration($0))" } ?? "") + ", \(goal.runsPerWeek) runs a week.")
        if let meters = goal.recentRaceMeters, let seconds = goal.recentRaceSeconds {
            lines.append("Runner's recent race: \(RunFormat.kilometersShort(meters)) km in \(RunFormat.duration(seconds)).")
        }
        lines.append("App's numbers: \(f1(assessment.weeklyKmLast4)) km/week (last 4 weeks), longest run \(f1(assessment.longestRunKm)) km (last 8 weeks), VDOT \(assessment.vdot.map(f1) ?? "unknown").")
        lines += memoryLines(notes, calendar: calendar)
        lines.append("")
        lines.append("Runs in Apple Health, last 12 weeks, after merging duplicates (start, km, moving time, pace, avg HR, app):")
        for run in recent {
            lines.append("- \(f.string(from: run.startDate)): \(RunFormat.kilometersShort(run.distanceMeters)) km, \(RunFormat.duration(run.duration)), \(RunFormat.pace(run.pace)) /km, " +
                         "\(run.averageHeartRate.map { "\(Int($0)) bpm" } ?? "no HR"), \(run.sourceName.isEmpty ? "unknown app" : run.sourceName)")
        }
        if !duplicates.isEmpty {
            lines.append("")
            lines.append("Already merged by the app (same run from several apps, one copy kept):")
            for group in duplicates.prefix(30) {
                lines.append("- \(f.string(from: group.kept.startDate)) \(RunFormat.kilometersShort(group.kept.distanceMeters)) km kept from \(group.kept.sourceName); dropped " +
                             group.dropped.map { "\($0.sourceName) \(RunFormat.kilometersShort($0.distanceMeters)) km" }.joined(separator: ", "))
            }
        }
        return lines.joined(separator: "\n")
    }

    public static let calibrationRequest = """
    Before the app builds my plan, check my running data. Apple Health often holds the same run more than once \
    (from the Watch, Strava, Runna and others). The app already merged the copies it found, listed above. Look for \
    remaining problems: the same run counted twice (overlapping times, similar distance), walks, hikes or rides \
    logged as runs, GPS errors (impossible paces or distances), treadmill runs with wrong distances, and long gaps.
    Then give the starting point the plan should use, based only on the runs you trust:
    - weeklyKm: my real average weekly distance over the last 4 weeks
    - longestRunKm: my longest trustworthy run of the last 8 weeks
    - vdot: a Jack Daniels VDOT estimate from my best trustworthy effort (treat training runs as slightly below \
    race effort), or 0 to keep the app's value
    - dataIssues: what you found, as short sentences written to me (empty list if the data looks right)
    """

    public static let calibrationSchema: [String: Any] = [
        "type": "object",
        "properties": [
            "weeklyKm": ["type": "number", "description": "Average weekly km over the last 4 weeks, trusted runs only"],
            "longestRunKm": ["type": "number", "description": "Longest trusted run of the last 8 weeks, km"],
            "vdot": ["type": "number", "description": "VDOT estimate, or 0 to keep the app's"],
            "dataIssues": ["type": "array", "items": ["type": "string"], "description": "Problems found, short sentences to the runner"],
        ],
        "required": ["weeklyKm", "longestRunKm", "vdot", "dataIssues"],
        "additionalProperties": false,
    ]

    public static func parseCalibration(_ text: String) throws -> PlanCalibration {
        // Tolerate a stray code fence around the JSON.
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}") { json = String(json[start...end]) }
        return try JSONDecoder().decode(PlanCalibration.self, from: Data(json.utf8))
    }

    // MARK: Changing a session

    /// Asks the coach to rewrite one session as structured steps, following the runner's wish.
    public static func sessionEditRequest(session: PlannedSession, paces: TrainingPaces, wish: String) -> String {
        let p = paces
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "EEEE yyyy-MM-dd"
        var lines = [
            "Rewrite one session of my plan as structured steps.",
            "Session: \(session.title) on \(day.string(from: session.date)), \(session.kind.rawValue), about \(f1(session.distanceKm)) km.",
            "Current steps:",
        ]
        for block in SessionBuilder.blocks(from: session.steps) {
            let steps = block.steps.map { step -> String in
                var text = "\(step.kind.rawValue) \(step.label) \(step.lengthText)"
                if let pace = step.pace { text += " at \(pace.formatted) /km" }
                return text
            }.joined(separator: "; ")
            lines.append(block.repeats > 1 ? "- \(block.repeats) times: \(steps)" : "- \(steps)")
        }
        lines.append("My paces (min/km): easy \(p.easy.formatted), long \(p.long.formatted), marathon \(p.marathon.formatted), threshold \(p.threshold.formatted), interval \(p.interval.formatted), fast repeats \(p.repetition.formatted), race \(p.race.formatted).")
        lines.append("What I want: \(wish)")
        lines.append("""
        Answer with blocks. A block is run `repeats` times; put a warm up and a cool down in blocks of their own with repeats 1. \
        Each step ends after `meters` or after `seconds` (set the other to 0). Pick a pace `zone` from my paces, or `custom` with \
        paceFastSeconds and paceSlowSeconds in seconds per km (0 otherwise), or `none` for a walk or standing rest. \
        Recoveries have kind `recover`. Keep the purpose of the session and about the same total distance unless I ask otherwise, \
        and keep it safe for where I am in the plan. `label` is a short name for a step, in the language of my request. \
        `note` is one or two sentences to me on what changed and why.
        """)
        return lines.joined(separator: "\n")
    }

    public static let sessionSchema: [String: Any] = {
        let step: [String: Any] = [
            "type": "object",
            "properties": [
                "kind": ["type": "string", "enum": ["warmup", "run", "recover", "cooldown"]],
                "label": ["type": "string"],
                "meters": ["type": "number"],
                "seconds": ["type": "number"],
                "zone": ["type": "string", "enum": PaceZone.allCases.map(\.rawValue) + ["custom"]],
                "paceFastSeconds": ["type": "number"],
                "paceSlowSeconds": ["type": "number"],
            ],
            "required": ["kind", "label", "meters", "seconds", "zone", "paceFastSeconds", "paceSlowSeconds"],
            "additionalProperties": false,
        ]
        let block: [String: Any] = [
            "type": "object",
            "properties": [
                "repeats": ["type": "integer"],
                "steps": ["type": "array", "items": step],
            ],
            "required": ["repeats", "steps"],
            "additionalProperties": false,
        ]
        return [
            "type": "object",
            "properties": [
                "title": ["type": "string", "description": "Short session name"],
                "note": ["type": "string", "description": "What changed and why, to the runner"],
                "blocks": ["type": "array", "items": block],
            ],
            "required": ["title", "note", "blocks"],
            "additionalProperties": false,
        ]
    }()

    /// The coach's rewritten session.
    public struct SessionProposal: Equatable, Sendable {
        public var title: String
        public var note: String
        public var blocks: [StepBlock]
    }

    private struct RawProposal: Decodable {
        struct Step: Decodable {
            var kind: String, label: String, meters: Double, seconds: Double, zone: String, paceFastSeconds: Double, paceSlowSeconds: Double
        }
        struct Block: Decodable { var repeats: Int, steps: [Step] }
        var title: String, note: String, blocks: [Block]
    }

    public static func parseSession(_ text: String, paces: TrainingPaces) throws -> SessionProposal {
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = json.firstIndex(of: "{"), let end = json.lastIndex(of: "}") { json = String(json[start...end]) }
        let raw = try JSONDecoder().decode(RawProposal.self, from: Data(json.utf8))
        var blocks: [StepBlock] = []
        for block in raw.blocks {
            let steps = block.steps.compactMap { s -> WorkoutStep? in
                let kind = WorkoutStep.Kind(rawValue: s.kind) ?? .run
                let meters = s.meters > 0 ? min(s.meters, 60_000) : nil
                let seconds = meters == nil && s.seconds > 0 ? min(s.seconds, 6 * 3600) : nil
                guard meters != nil || seconds != nil else { return nil }
                var pace: PaceRange?
                if s.zone == "custom" {
                    if s.paceFastSeconds >= 150, s.paceSlowSeconds >= 150, s.paceFastSeconds <= 900, s.paceSlowSeconds <= 900 {
                        pace = PaceRange(fast: s.paceFastSeconds, slow: s.paceSlowSeconds)
                    }
                } else {
                    pace = PaceZone(rawValue: s.zone)?.range(in: paces)
                }
                let label = s.label.trimmingCharacters(in: .whitespacesAndNewlines)
                return WorkoutStep(id: 0, kind: kind, label: label.isEmpty ? defaultLabel(kind) : String(label.prefix(40)),
                                   meters: meters, seconds: seconds, pace: pace)
            }
            if !steps.isEmpty { blocks.append(StepBlock(repeats: min(max(1, block.repeats), 30), steps: steps)) }
        }
        guard !blocks.isEmpty else { throw ResponseError.api(L10n.tr("The coach did not send any steps. Try again.")) }
        return SessionProposal(title: raw.title, note: raw.note, blocks: blocks)
    }

    public static func defaultLabel(_ kind: WorkoutStep.Kind) -> String {
        switch kind {
        case .warmup: return L10n.tr("Warm up")
        case .run: return L10n.tr("Run")
        case .recover: return L10n.tr("Recover")
        case .cooldown: return L10n.tr("Cool down")
        }
    }

    // MARK: After a run

    /// Asks for the coach's follow-up on a run that just came in.
    public static func runFeedbackRequest(run: RunSummary, session: PlannedSession?, changes: [String], review: SessionReview? = nil) -> String {
        var text = "I just finished a run: \(RunFormat.kilometersShort(run.distanceMeters)) km in \(RunFormat.duration(run.duration)) (\(RunFormat.pace(run.pace)) /km"
        if let hr = run.averageHeartRate { text += ", average heart rate \(Int(hr))" }
        text += "). "
        if let session {
            text += "It was planned as: \(session.title), \(session.summary). "
        } else {
            text += "It was not in the plan. "
        }
        if let review {
            text += "The parts as I ran them\(review.isEstimate ? " (worked out from GPS, so roughly)" : ""): \(review.coachText). "
        }
        if !changes.isEmpty {
            text += "The app made these changes after it: " + changes.joined(separator: " ") + " "
        }
        text += "Give me your follow-up in about 80 words: how it went against the plan, what it means for my next sessions, and one tip."
        if review != nil { text += " Say which parts were good and what to watch in this kind of session next time." }
        return text
    }

    /// The coach's words without a language model: a summary built from the assessment.
    public static func offlineReview(plan: TrainingPlan, now: Date, calendar: Calendar = .current) -> String {
        let a = plan.assessment
        var parts: [String] = []
        let weeks = plan.weeksToGo(from: now, calendar: calendar)
        if let predicted = a.predictedTime {
            parts.append(L10n.tr("%@ weeks to %@. Your recent runs point to about %@ for a %@ today, from %@ km a week.",
                                 "\(weeks)", plan.goal.title, RunFormat.duration(predicted), plan.goal.distance.name,
                                 String(format: "%.1f", locale: Locale.current, a.weeklyKmLast4)))
        } else {
            parts.append(L10n.tr("%@ weeks to %@. We start gently and learn your pace from your first runs.", "\(weeks)", plan.goal.title))
        }
        // German nouns keep their capital letter.
        let inSentence = { (title: String) in AppLanguage.current == .german ? title : title.lowercased() }
        if let strength = a.strengths.first { parts.append(L10n.tr("Build on: %@.", inSentence(strength.title))) }
        let focus = a.focusAreas.map { inSentence($0.title) }
        if !focus.isEmpty { parts.append(L10n.tr("The plan works on: %@.", focus.joined(separator: ", "))) }
        parts.append(L10n.tr("Keep easy runs at %@ /km, even if it feels slow.", plan.paces.easy.formatted))
        return parts.joined(separator: " ")
    }

    static func f1(_ value: Double) -> String { String(format: "%.1f", value) }
}

/// A short version of the plan for the Watch, which keeps the next two weeks.
public struct WatchPlan: Codable, Equatable, Sendable {
    public var goalTitle: String
    public var raceDate: Date
    public var sessions: [PlannedSession]
    /// For heart rate cues during a run. Optional so an older Watch app still reads the plan.
    public var maxHeartRate: Double?
    /// Which voice cues the runner wants, set on the iPhone.
    public var voiceOptions: LiveCoach.Options?
    /// Sessions the iPhone knows were run, also on another day than planned. Nil when the iPhone
    /// had not read the runs yet, or has an older app.
    public var doneIDs: Set<UUID>?

    public init(goalTitle: String, raceDate: Date, sessions: [PlannedSession], maxHeartRate: Double? = nil, voiceOptions: LiveCoach.Options? = nil, doneIDs: Set<UUID>? = nil) {
        self.doneIDs = doneIDs
        self.goalTitle = goalTitle
        self.raceDate = raceDate
        self.sessions = sessions
        self.maxHeartRate = maxHeartRate
        self.voiceOptions = voiceOptions
    }

    /// `runs` are the runs in Health, or nil when they have not been read yet.
    public init(plan: TrainingPlan, now: Date, days: Int = 14, runs: [RunSummary]? = nil, maxHeartRate: Double? = nil, voiceOptions: LiveCoach.Options? = nil, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        let sessions = plan.allSessions.filter { $0.date >= start && $0.date < end }
        let doneIDs = runs.map { runs in
            let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
            return Set(sessions.map(\.id).filter { statuses[$0]?.run != nil })
        }
        self.init(goalTitle: plan.goal.title, raceDate: plan.goal.raceDate, sessions: sessions,
                  maxHeartRate: maxHeartRate, voiceOptions: voiceOptions, doneIDs: doneIDs)
    }

    /// The day's session and whether it was run. `runs` are the runs the Watch knows itself, so
    /// this is right straight after a run without the iPhone. As on the iPhone, any run of the
    /// day counts, each for one session. With several sessions, the first one still to do is given.
    public func today(_ date: Date, runs: [RunSummary], calendar: Calendar = .current) -> TodaysSession? {
        let planned = sessions.filter { calendar.isDate($0.date, inSameDayAs: date) }
        var unused = RunStats.mergeDuplicates(runs.filter { calendar.isDate($0.startDate, inSameDayAs: date) }).runs
            .filter { $0.distanceMeters >= TrainingPlan.minimumRunMeters }
            .sorted { $0.startDate < $1.startDate }
        var last: TodaysSession?
        for session in planned {
            let run = unused.isEmpty ? nil : unused.removeFirst()
            let isDone = run != nil || doneIDs?.contains(session.id) == true
            last = TodaysSession(session: session, isDone: isDone, run: run)
            if !isDone { break }
        }
        return last
    }

    public func next(after date: Date, calendar: Calendar = .current) -> PlannedSession? {
        let day = calendar.startOfDay(for: date)
        return sessions.first {
            $0.date > day && !calendar.isDate($0.date, inSameDayAs: day) && doneIDs?.contains($0.id) != true
        }
    }
}

/// The day's planned session on the Watch.
public struct TodaysSession: Equatable, Sendable {
    public var session: PlannedSession
    public var isDone: Bool
    /// The run that completed it. Nil when only the iPhone knows the run.
    public var run: RunSummary?
}
