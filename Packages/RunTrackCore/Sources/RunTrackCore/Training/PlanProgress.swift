import Foundation

public enum SessionStatus: Equatable, Sendable {
    case done(RunSummary)
    case missed
    case today
    case upcoming

    public var run: RunSummary? {
        if case .done(let run) = self { return run }
        return nil
    }
}

extension TrainingPlan {
    /// A shorter run does not count as a planned session.
    static let minimumRunMeters = 1000.0

    /// Which planned sessions were run. A run on the session's day counts, or one a day
    /// either side when that day has no session of its own. Each run counts once.
    public func statuses(runs: [RunSummary], now: Date, calendar: Calendar = .current) -> [UUID: SessionStatus] {
        let today = calendar.startOfDay(for: now)
        let sessions = allSessions
        let matched = Self.match(sessions, to: runs, calendar: calendar)

        var result: [UUID: SessionStatus] = [:]
        for session in sessions {
            let day = calendar.startOfDay(for: session.date)
            if let run = matched[session.id] {
                result[session.id] = .done(run)
            } else if day < today {
                result[session.id] = .missed
            } else if day == today {
                result[session.id] = .today
            } else {
                result[session.id] = .upcoming
            }
        }
        return result
    }

    /// The run each session was done with, by session.
    static func match(_ sessions: [PlannedSession], to runs: [RunSummary], calendar: Calendar) -> [UUID: RunSummary] {
        let candidates = runs.filter { $0.distanceMeters >= Self.minimumRunMeters }.sorted { $0.startDate < $1.startDate }
        var used = Set<UUID>()
        var matched: [UUID: RunSummary] = [:]
        let plannedDays = Set(sessions.map { calendar.startOfDay(for: $0.date) })

        for session in sessions {
            if let run = candidates.first(where: { !used.contains($0.id) && calendar.isDate($0.startDate, inSameDayAs: session.date) }) {
                used.insert(run.id)
                matched[session.id] = run
            }
        }
        for session in sessions where matched[session.id] == nil {
            let run = candidates.first { run in
                guard !used.contains(run.id) else { return false }
                let day = calendar.startOfDay(for: run.startDate)
                let gap = abs(calendar.dateComponents([.day], from: calendar.startOfDay(for: session.date), to: day).day ?? 99)
                return gap == 1 && !plannedDays.contains(day)
            }
            if let run {
                used.insert(run.id)
                matched[session.id] = run
            }
        }
        return matched
    }

    /// The planned session a run was, if any.
    public func session(for runID: UUID, runs: [RunSummary], now: Date, calendar: Calendar = .current) -> PlannedSession? {
        let statuses = statuses(runs: runs, now: now, calendar: calendar)
        return allSessions.first { statuses[$0.id]?.run?.id == runID }
    }

    /// Kilometers run in a plan week, whether or not they matched a session.
    public func kilometersRun(in week: PlanWeek, runs: [RunSummary], calendar: Calendar = .current) -> Double {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: week.startDate) else { return 0 }
        return runs.filter { interval.contains($0.startDate) }.reduce(0) { $0 + $1.distanceMeters } / 1000
    }

    /// Every planned session of the week was run, and the distance is about what was planned.
    /// The planned kilometers of sessions with timed parts are an estimate, so a runner who did
    /// everything can end up a little below them. The share is the one the weekly check calls "on track".
    public func isComplete(_ week: PlanWeek, runs: [RunSummary], now: Date, calendar: Calendar = .current) -> Bool {
        guard !week.sessions.isEmpty else { return false }
        let statuses = statuses(runs: runs, now: now, calendar: calendar)
        return week.sessions.allSatisfy { statuses[$0.id]?.run != nil }
            && kilometersRun(in: week, runs: runs, calendar: calendar) >= week.plannedKm * Self.onTrackShare
    }

    /// Share of the planned kilometers from which a week counts as run as planned.
    static let onTrackShare = 0.85

    /// Whole weeks until race day.
    public func weeksToGo(from now: Date, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.weekOfYear], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: goal.raceDate)).weekOfYear ?? 0)
    }

    public func daysToGo(from now: Date, calendar: Calendar = .current) -> Int {
        max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: goal.raceDate)).day ?? 0)
    }
}

extension PlanGenerator {
    /// Once a week, looks at what was actually run last week and reshapes the rest of the
    /// plan: hold the load after a light week, ease back after a missed one, and update
    /// paces when the runs show more speed. Sessions already in the past stay as they were.
    public static func adapt(_ plan: TrainingPlan, notes: [CoachNote] = [], runs: [RunSummary], now: Date, calendar: Calendar = .current) -> TrainingPlan {
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return plan }
        if let last = plan.lastAdaptedWeek, last >= thisWeek { return plan }
        let knowledge = CoachKnowledge(plan: plan, notes: notes, runs: runs, now: now, calendar: calendar)
        var plan = plan
        plan.lastAdaptedWeek = thisWeek
        guard let current = plan.weeks.firstIndex(where: { calendar.isDate($0.startDate, inSameDayAs: thisWeek) }), current > 0 else { return plan }

        let previous = plan.weeks[current - 1]
        let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
        let planned = max(0.1, previous.plannedKm)
        let done = plan.kilometersRun(in: previous, runs: runs, calendar: calendar)
        let compliance = done / planned
        let longSession = previous.sessions.first { $0.kind == .long }
        let longDone = longSession.map { statuses[$0.id]?.run != nil } ?? true
        let doneSessions = previous.sessions.filter { statuses[$0.id]?.run != nil }.count

        // The load of the last normal (not recovery) week is the level to continue from.
        let levelWeek = plan.weeks[..<current].last { !$0.isRecoveryWeek && $0.phase != .taper && $0.phase != .race } ?? previous
        var levelKm = levelWeek.plannedKm
        if levelWeek.number == 1 {
            // The first week may have started mid-week and be shorter than the runner's real load.
            levelKm = max(levelKm, startingLoad(assessment: plan.assessment, goal: plan.goal).km)
        }
        let levelLong = levelWeek.sessions.first { $0.kind == .long }?.distanceKm ?? 5
        var rampKm = true, rampLong = true
        let doneText = L10n.tr("%@ of %@ km, %@ of %@ sessions", String(format: "%.0f", done), String(format: "%.0f", planned), "\(doneSessions)", "\(previous.sessions.count)")
        var texts: [String] = []

        if compliance >= TrainingPlan.onTrackShare {
            if !longDone {
                rampLong = false
                texts.append(L10n.tr("Week %@: %@, but no long run. This week's long run stays the same length instead of growing.", "\(previous.number)", "\(doneText)"))
            } else if compliance > 1.3 {
                texts.append(L10n.tr("Week %@: %@. More than planned, nice! The plan still builds gradually to keep injuries away.", "\(previous.number)", "\(doneText)"))
            } else {
                texts.append(L10n.tr("Week %@: %@. On track, so the plan builds as intended.", "\(previous.number)", "\(doneText)"))
            }
        } else if compliance >= 0.55 {
            rampKm = false
            rampLong = longDone
            texts.append(L10n.tr("Week %@: %@. This week repeats the same load instead of building, so nothing gets rushed.", "\(previous.number)", "\(doneText)"))
        } else {
            rampKm = false
            rampLong = false
            levelKm *= 0.8
            texts.append(L10n.tr("Week %@ was light (%@). This week eases back in at about 80%% before building again.", "\(previous.number)", "\(doneText)"))
        }

        // The runner told the coach why the week was light.
        if compliance < TrainingPlan.onTrackShare, let reason = knowledge.reason(from: previous.startDate, to: thisWeek.addingTimeInterval(-1)) {
            texts[texts.count - 1] += " " + reason
        }

        var assessment = FitnessAssessor.assess(runs: runs, goal: plan.goal, now: now, calendar: calendar,
                                                duplicatesMerged: plan.assessment.duplicatesMerged ?? 0,
                                                knowledge: knowledge)
        // Keep what the coach found in the data when the plan was made.
        if !assessment.has(.data), let data = plan.assessment.findings.first(where: { $0.area == .data }) {
            assessment.findings.insert(data, at: 0)
        }
        if let newVDOT = assessment.vdot {
            if newVDOT >= plan.paces.vdot + 0.5 {
                plan.paces = TrainingPaces(vdot: newVDOT, raceMeters: plan.goal.distance.meters, targetTime: plan.goal.targetTime)
                texts.append(L10n.tr("Your recent runs show more speed, so session paces are a little quicker from now on (easy %@ /km).", "\(plan.paces.easy.formatted)"))
            } else if newVDOT <= plan.paces.vdot - 2 && compliance < 0.55 {
                plan.paces = TrainingPaces(vdot: newVDOT, raceMeters: plan.goal.distance.meters, targetTime: plan.goal.targetTime)
                texts.append(L10n.tr("Paces are eased a little to match how your recent runs went."))
            }
        }
        plan.assessment = assessment

        let starts = plan.weeks.map(\.startDate)
        let phases = plan.weeks.map(\.phase)
        let topKm = plan.weeks[..<current].map(\.plannedKm).max() ?? levelKm
        let topLong = plan.weeks[..<current].flatMap(\.sessions).filter { $0.kind == .long }.map(\.distanceKm).max() ?? levelLong
        var rebuilt = buildWeeks(goal: plan.goal, assessment: assessment, paces: plan.paces, starts: starts, phases: phases,
                                 from: current, baselineKm: levelKm, baselineLong: levelLong, rampKm: rampKm, rampLong: rampLong,
                                 peakSoFarKm: topKm, peakSoFarLong: topLong, earliest: now, calendar: calendar)
        // Keep what is already behind us in the current week.
        let today = calendar.startOfDay(for: now)
        if !rebuilt.isEmpty {
            let kept = plan.weeks[current].sessions.filter { $0.date < today }
            rebuilt[0].sessions = (kept + rebuilt[0].sessions).sorted { $0.date < $1.date }
        }
        let previousSessions = Array(plan.weeks[current...].flatMap(\.sessions))
        rebuilt = keepRunnerChoices(from: previousSessions, in: rebuilt, from: today, calendar: calendar)
        rebuilt = keepMoves(from: previousSessions, skipped: plan.skippedDays ?? [], in: rebuilt, from: today, calendar: calendar)
        plan.skippedDays = plan.skippedDays?.filter { $0 >= today }
        plan.weeks = Array(plan.weeks[..<current]) + rebuilt
        plan.adjustments.append(contentsOf: texts.map { PlanAdjustment(date: now, text: $0) })
        return plan
    }

    /// The weekly rebuild makes new sessions. Sessions the runner or coach changed stay as they
    /// were, and a route picked for a day stays with that day's session. Moved sessions are
    /// handled by `keepMoves`.
    static func keepRunnerChoices(from old: [PlannedSession], in weeks: [PlanWeek], from today: Date, calendar: Calendar) -> [PlanWeek] {
        var weeks = weeks
        for previous in old where previous.date >= today && previous.movedFrom == nil && (previous.isCustom == true || previous.routeID != nil) {
            guard let w = weeks.firstIndex(where: { week in week.sessions.contains { calendar.isDate($0.date, inSameDayAs: previous.date) } }),
                  let i = weeks[w].sessions.firstIndex(where: { calendar.isDate($0.date, inSameDayAs: previous.date) }) else { continue }
            if previous.isCustom == true {
                weeks[w].sessions[i] = previous
            } else {
                weeks[w].sessions[i].routeID = previous.routeID
            }
        }
        return weeks
    }
}
