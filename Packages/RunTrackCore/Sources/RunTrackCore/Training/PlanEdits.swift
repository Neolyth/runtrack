import Foundation

/// One session changing day because the runner moved a run.
public struct SessionMove: Equatable, Sendable, Identifiable {
    public var sessionID: UUID
    public var title: String
    public var from: Date
    /// The new day, or nil when no free day was left in its week and it is dropped.
    public var to: Date?

    public var id: UUID { sessionID }

    public init(sessionID: UUID, title: String, from: Date, to: Date?) {
        self.sessionID = sessionID
        self.title = title
        self.from = from
        self.to = to
    }
}

extension PlanGenerator {
    /// The days a session can move to: from today up to the day before the race.
    /// Nil for the race itself and for a plan whose race is already behind.
    public static func moveRange(for session: PlannedSession, in plan: TrainingPlan, now: Date, calendar: Calendar = .current) -> ClosedRange<Date>? {
        guard session.kind != .race else { return nil }
        let today = calendar.startOfDay(for: now)
        let race = calendar.startOfDay(for: plan.raceSession?.date ?? plan.goal.raceDate)
        guard let last = calendar.date(byAdding: .day, value: -1, to: race), last >= today else { return nil }
        return today...last
    }

    /// Moves a session to another day. With `shiftFollowing`, a move to a later day also
    /// pushes the next sessions back where they would now come too close: a rest day the plan
    /// had between two runs stays a rest day, and no day gets two runs. Sessions only shift
    /// within the week of the new day and never past the race; one that no longer fits is dropped.
    /// Without it, or when moving to an earlier day, a session already on the new day
    /// swaps places with the moved one.
    ///
    /// Returns the plan and every change, the moved session first. Call it with the same
    /// arguments to show the runner what would happen before saving.
    public static func move(_ plan: TrainingPlan, sessionID: UUID, to day: Date, shiftFollowing: Bool,
                            runs: [RunSummary] = [], now: Date, calendar: Calendar = .current) -> (plan: TrainingPlan, moves: [SessionMove]) {
        guard let session = plan.allSessions.first(where: { $0.id == sessionID }),
              let range = moveRange(for: session, in: plan, now: now, calendar: calendar) else { return (plan, []) }
        let target = min(max(calendar.startOfDay(for: day), range.lowerBound), range.upperBound)
        let oldDay = calendar.startOfDay(for: session.date)
        guard target != oldDay else { return (plan, []) }

        let statuses = plan.statuses(runs: runs, now: now, calendar: calendar)
        func isDone(_ s: PlannedSession) -> Bool { statuses[s.id]?.run != nil }
        func dayOf(_ s: PlannedSession) -> Date { calendar.startOfDay(for: s.date) }
        func days(_ a: Date, _ b: Date) -> Int { calendar.dateComponents([.day], from: a, to: b).day ?? 0 }
        func add(_ n: Int, to d: Date) -> Date { calendar.date(byAdding: .day, value: n, to: d) ?? d }

        let sorted = plan.allSessions.sorted { $0.date < $1.date }
        let raceDay = plan.raceSession.map(dayOf)
        var newDays: [UUID: Date] = [sessionID: target]
        var dropped: [UUID] = []

        if shiftFollowing && target > oldDay {
            var prevDay = target
            var prevOriginal = oldDay
            // Only this week moves; next week starts as planned.
            let weekEnd = calendar.dateInterval(of: .weekOfYear, for: target).map { add(-1, to: calendar.startOfDay(for: $0.end)) } ?? target
            for next in sorted where next.id != sessionID && dayOf(next) > oldDay && dayOf(next) >= target {
                let nextDay = dayOf(next)
                if next.kind == .race || isDone(next) || nextDay > weekEnd { break }
                // Keep a rest day where the plan had one, and never two runs on one day.
                let need = max(1, min(2, days(prevOriginal, nextDay)))
                if days(prevDay, nextDay) >= need { break }
                var limit = weekEnd
                if let raceDay { limit = min(limit, add(-1, to: raceDay)) }
                var newDay = add(need, to: prevDay)
                if newDay > limit { newDay = add(1, to: prevDay) }
                if newDay > limit {
                    dropped.append(next.id)
                } else {
                    newDays[next.id] = newDay
                    prevDay = newDay
                }
                prevOriginal = nextDay
            }
        } else if let other = sorted.first(where: { $0.id != sessionID && dayOf($0) == target && !isDone($0) && $0.kind != .race }),
                  oldDay >= range.lowerBound {
            newDays[other.id] = oldDay
        }

        var result = plan
        var moves: [SessionMove] = []
        var movedSessions: [PlannedSession] = []
        let changed = Set(newDays.keys).union(dropped)
        for w in result.weeks.indices {
            result.weeks[w].sessions.removeAll { s in
                guard changed.contains(s.id) else { return false }
                if let day = newDays[s.id] {
                    var moved = s
                    moved.date = sameTime(as: s.date, on: day, calendar: calendar)
                    if moved.movedFrom == nil { moved.movedFrom = dayOf(s) }
                    if let origin = moved.movedFrom, calendar.isDate(origin, inSameDayAs: day) { moved.movedFrom = nil }
                    movedSessions.append(moved)
                    moves.append(SessionMove(sessionID: s.id, title: s.title, from: s.date, to: moved.date))
                } else {
                    result.skippedDays = (result.skippedDays ?? []) + [calendar.startOfDay(for: s.movedFrom ?? s.date)]
                    moves.append(SessionMove(sessionID: s.id, title: s.title, from: s.date, to: nil))
                }
                return true
            }
        }
        for moved in movedSessions { insert(moved, into: &result.weeks, calendar: calendar) }
        moves.sort { a, b in a.sessionID == sessionID || (b.sessionID != sessionID && a.from < b.from) }
        result.skippedDays = result.skippedDays?.filter { $0 >= calendar.startOfDay(for: now) }
        result.adjustments.append(PlanAdjustment(date: now, text: moveNote(moves, calendar: calendar)))
        return (result, moves)
    }

    /// Takes a session out of the plan. The weekly rebuild leaves its day free.
    public static func skip(_ plan: TrainingPlan, sessionID: UUID, now: Date, calendar: Calendar = .current) -> TrainingPlan {
        guard let session = plan.allSessions.first(where: { $0.id == sessionID }) else { return plan }
        var result = plan
        for w in result.weeks.indices { result.weeks[w].sessions.removeAll { $0.id == sessionID } }
        result.skippedDays = ((result.skippedDays ?? []) + [calendar.startOfDay(for: session.movedFrom ?? session.date)])
            .filter { $0 >= calendar.startOfDay(for: now) }
        result.adjustments.append(PlanAdjustment(date: now, text: L10n.tr("You skipped %@ on %@.", "\(session.title)", "\(dayText(session.date, calendar))")))
        return result
    }

    /// "Easy run moves from Monday 21 to Tuesday 22. Tempo moves from Wednesday 23 to Thursday 24."
    static func moveNote(_ moves: [SessionMove], calendar: Calendar) -> String {
        moves.map { move in
            if let to = move.to {
                return L10n.tr("%@ moves from %@ to %@.", "\(move.title)", "\(dayText(move.from, calendar))", "\(dayText(to, calendar))")
            }
            return L10n.tr("%@ on %@ is dropped: no free day left that week.", "\(move.title)", "\(dayText(move.from, calendar))")
        }.joined(separator: " ")
    }

    static func dayText(_ date: Date, _ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("EEEEd")
        return f.string(from: date)
    }

    static func sameTime(as date: Date, on day: Date, calendar: Calendar) -> Date {
        let time = calendar.dateComponents([.hour, .minute, .second], from: date)
        return calendar.date(bySettingHour: time.hour ?? 0, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
    }

    /// Puts a session into the plan week that holds its date, in date order.
    static func insert(_ session: PlannedSession, into weeks: inout [PlanWeek], calendar: Calendar) {
        let w = weeks.lastIndex { calendar.startOfDay(for: $0.startDate) <= session.date } ?? 0
        guard weeks.indices.contains(w) else { return }
        weeks[w].sessions.append(session)
        weeks[w].sessions.sort { $0.date < $1.date }
    }

    /// The weekly rebuild makes new sessions on the plan's usual days. This puts the ones the
    /// runner moved back on the runner's days and keeps skipped days free.
    static func keepMoves(from old: [PlannedSession], skipped: [Date], in weeks: [PlanWeek], from today: Date, calendar: Calendar) -> [PlanWeek] {
        var weeks = weeks
        let moved = old.filter { $0.date >= today && $0.movedFrom != nil }
        var replaced = Set<UUID>()
        var placed: [PlannedSession] = []
        let rebuilt = weeks.flatMap(\.sessions)
        for previous in moved {
            guard let origin = previous.movedFrom else { continue }
            let counterpart = rebuilt.first { !replaced.contains($0.id) && calendar.isDate($0.date, inSameDayAs: origin) && $0.kind != .race }
            if let counterpart { replaced.insert(counterpart.id) }
            if let counterpart, previous.isCustom != true {
                var session = counterpart
                session.id = previous.id
                session.date = previous.date
                session.movedFrom = origin
                session.routeID = previous.routeID ?? counterpart.routeID
                placed.append(session)
            } else {
                placed.append(previous)
            }
        }
        let placedDays = Set(placed.map { calendar.startOfDay(for: $0.date) })
        let skippedDays = Set(skipped.map { calendar.startOfDay(for: $0) })
        for w in weeks.indices {
            weeks[w].sessions.removeAll { s in
                let day = calendar.startOfDay(for: s.date)
                return replaced.contains(s.id) || (s.kind != .race && skippedDays.contains(day) && !placedDays.contains(day))
            }
        }
        for session in placed { insert(session, into: &weeks, calendar: calendar) }
        return weeks
    }
}
