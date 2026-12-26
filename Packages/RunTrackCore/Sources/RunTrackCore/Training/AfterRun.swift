import Foundation

extension PlanGenerator {
    /// Runs the plan has not reacted to yet, oldest first. Runs from before the plan was
    /// made were already part of its assessment.
    public static func unreviewedRuns(in plan: TrainingPlan, runs: [RunSummary], now: Date) -> [RunSummary] {
        let reviewed = Set(plan.reviewedRunIDs ?? [])
        return runs.filter { !reviewed.contains($0.id) && $0.startDate >= plan.createdAt && $0.startDate <= now && $0.distanceMeters >= 1000 }
            .sorted { $0.startDate < $1.startDate }
    }

    /// Reacts to one new run right away, without waiting for the weekly check: a run much
    /// longer than planned shortens the next easy run, an easy run done too fast gets a
    /// word about it, and so on. Returns the plan and what changed, in plain words.
    public static func react(_ plan: TrainingPlan, to run: RunSummary, runs: [RunSummary], now: Date, calendar: Calendar = .current) -> (plan: TrainingPlan, notes: [String]) {
        var plan = plan
        plan.reviewedRunIDs = (plan.reviewedRunIDs ?? []) + [run.id]
        var notes: [String] = []
        let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
        let km = run.distanceMeters / 1000
        let ranText = String(format: "%.1f km", locale: Locale.current, km)

        guard let session = plan.allSessions.first(where: { statuses[$0.id]?.run?.id == run.id }) else {
            notes.append(L10n.tr("%@ extra run, not in the plan. It counts toward this week's distance.", "\(ranText)"))
            plan.adjustments.append(contentsOf: notes.map { PlanAdjustment(date: now, text: $0) })
            return (plan, notes)
        }

        let ratio = session.distanceKm > 0 ? km / session.distanceKm : 1
        if session.kind != .race && ratio > 1.3 {
            let excess = km - session.distanceKm
            if let (w, i) = nextEasySession(in: plan, after: run.startDate, calendar: calendar) {
                let easy = plan.weeks[w].sessions[i]
                let shorter = round(max(3, easy.distanceKm - excess))
                if shorter < easy.distanceKm {
                    var replacement = PlanGenerator.easy(paces: plan.paces, km: shorter, date: easy.date,
                                                         slowDown: plan.assessment.has(.easyEffort))
                    replacement.id = easy.id
                    replacement.routeID = easy.routeID
                    plan.weeks[w].sessions[i] = replacement
                    notes.append(L10n.tr("%@ instead of %@: %@ easy run is now %@, so the week does not grow too fast.", "\(ranText)", "\(kmText(session.distanceKm))", "\(weekday(easy.date, calendar))", "\(kmText(shorter))"))
                }
            }
            if notes.isEmpty {
                notes.append(L10n.tr("%@ instead of %@. Strong, but keep the next runs as planned so the load builds gradually.", "\(ranText)", "\(kmText(session.distanceKm))"))
            }
        } else if ratio < 0.7 {
            notes.append(L10n.tr("Shorter than planned (%@ of %@). Fine now and then; if something hurt, take an extra easy day.", "\(ranText)", "\(kmText(session.distanceKm))"))
        }

        if let pace = run.pace?.secondsPerKilometer {
            let target: PaceRange? = session.kind == .easy || session.kind == .strides ? plan.paces.easy : (session.kind == .long ? plan.paces.long : nil)
            if let target, pace < target.fast - 15 {
                notes.append(L10n.tr("%@ at %@ /km, faster than the %@ target. Slower easy days build endurance and leave energy for the key sessions.", "\(session.title)", "\(Pace(secondsPerKilometer: pace).formatted)", "\(target.formatted)"))
            }
        }

        if notes.isEmpty {
            notes.append(L10n.tr("%@ done as planned: %@ at %@ /km.", "\(session.title)", "\(ranText)", "\(RunFormat.pace(run.pace))"))
        }
        plan.adjustments.append(contentsOf: notes.map { PlanAdjustment(date: now, text: $0) })
        return (plan, notes)
    }

    /// Moves a missed key session (tempo, intervals and so on) of this week onto a later
    /// easy day of the same week, in place of that easy run. Long runs are not squeezed in;
    /// the weekly check takes care of them. `known` is what the runner told the coach.
    public static func rescheduleMissed(_ plan: TrainingPlan, notes known: [CoachNote] = [], runs: [RunSummary], now: Date, calendar: Calendar = .current) -> (plan: TrainingPlan, notes: [String]) {
        guard let w = plan.weeks.firstIndex(where: { calendar.isDate($0.startDate, inSameDayAs: calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now) }) else { return (plan, []) }
        // Nothing hard is squeezed in while the runner is ill or hurt.
        if CoachKnowledge(weeks: [], notes: known, runs: [], now: now, calendar: calendar).wasUnwell(at: now) { return (plan, []) }
        var plan = plan
        let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
        let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: now) ?? now)
        var notes: [String] = []
        let missed = plan.weeks[w].sessions.filter { $0.kind.isQuality && statuses[$0.id] == .missed }
        for session in missed {
            let longDay = plan.weeks[w].sessions.first { $0.kind == .long }.map { calendar.startOfDay(for: $0.date) }
            guard let i = plan.weeks[w].sessions.firstIndex(where: { candidate in
                guard candidate.kind == .easy || candidate.kind == .strides, candidate.date >= tomorrow else { return false }
                // Not the day before the long run.
                if let longDay, let before = calendar.date(byAdding: .day, value: -1, to: longDay), calendar.isDate(candidate.date, inSameDayAs: before) { return false }
                return true
            }) else { continue }
            let easy = plan.weeks[w].sessions[i]
            var moved = session
            moved.date = easy.date
            plan.weeks[w].sessions[i] = moved
            plan.weeks[w].sessions.removeAll { $0.id == session.id && $0.date == session.date }
            plan.weeks[w].sessions.sort { $0.date < $1.date }
            notes.append(L10n.tr("%@ was missed on %@, so it moves to %@ in place of an easy run.", "\(session.title)", "\(weekday(session.date, calendar))", "\(weekday(easy.date, calendar))"))
        }
        plan.adjustments.append(contentsOf: notes.map { PlanAdjustment(date: now, text: $0) })
        return (plan, notes)
    }

    static func nextEasySession(in plan: TrainingPlan, after date: Date, calendar: Calendar) -> (Int, Int)? {
        let day = calendar.startOfDay(for: date)
        guard let w = plan.weeks.firstIndex(where: { calendar.dateInterval(of: .weekOfYear, for: $0.startDate)?.contains(date) ?? false }) else { return nil }
        guard let i = plan.weeks[w].sessions.firstIndex(where: { ($0.kind == .easy || $0.kind == .strides) && $0.date > day && $0.isCustom != true }) else { return nil }
        return (w, i)
    }

    static func weekday(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale.current
        f.dateFormat = "EEEE"
        return f.string(from: date)
    }
}
