import Foundation

/// Builds a periodized plan from a goal and the runner's recent runs, and adapts it
/// each week to what was actually run.
public enum PlanGenerator {
    /// Longest plan built. A race further away gets a longer base phase up to this.
    static let maxWeeks = 30

    /// `pastWeeks` is what earlier plans asked for.
    public static func makePlan(goal: TrainingGoal, runs: [RunSummary], now: Date, calendar: Calendar = .current,
                                duplicatesMerged: Int = 0, calibration: PlanCalibration? = nil, pastWeeks: [PlanWeek] = [], notes: [CoachNote] = []) -> TrainingPlan {
        let assessment = FitnessAssessor.assess(runs: runs, goal: goal, now: now, calendar: calendar,
                                                duplicatesMerged: duplicatesMerged, calibration: calibration,
                                                knowledge: CoachKnowledge(weeks: pastWeeks, notes: notes, runs: runs, now: now, calendar: calendar))
        let paces = TrainingPaces(vdot: assessment.planningVDOT, raceMeters: goal.distance.meters, targetTime: goal.targetTime)
        let starts = weekStarts(from: now, to: goal.raceDate, calendar: calendar)
        let layout = phases(weeks: starts.count, distance: goal.distance)
        let baseline = startingLoad(assessment: assessment, goal: goal)
        let weeks = buildWeeks(
            goal: goal, assessment: assessment, paces: paces, starts: starts, phases: layout,
            from: 0, baselineKm: baseline.km, baselineLong: baseline.long, rampKm: false, rampLong: false,
            peakSoFarKm: baseline.km, peakSoFarLong: baseline.long, earliest: now, calendar: calendar
        )
        return TrainingPlan(id: UUID(), goal: goal, createdAt: now, assessment: assessment, paces: paces,
                            weeks: weeks, adjustments: [], lastAdaptedWeek: starts.first, coachNote: nil,
                            calibration: calibration, reviewedRunIDs: runs.map(\.id), lastRunFeedback: nil,
                            pastWeeks: pastWeeks.isEmpty ? nil : pastWeeks)
    }

    // MARK: Layout

    static func weekStarts(from now: Date, to race: Date, calendar: Calendar) -> [Date] {
        guard let first = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              let last = calendar.dateInterval(of: .weekOfYear, for: max(race, now))?.start else { return [] }
        var starts: [Date] = []
        var week = first
        while week <= last {
            starts.append(week)
            guard let next = calendar.date(byAdding: .weekOfYear, value: 1, to: week) else { break }
            week = next
        }
        if starts.count > maxWeeks { starts = Array(starts.suffix(maxWeeks)) }
        return starts
    }

    /// Base, build, peak, taper and race week, in that order.
    static func phases(weeks n: Int, distance: RaceDistance) -> [PlanPhase] {
        guard n > 0 else { return [] }
        let taper = min(distance.taperWeeks, max(0, (n - 1) / 5))
        let rest = max(0, n - 1 - taper)
        let peak = rest >= 6 ? max(1, rest / 5) : (rest >= 3 ? 1 : 0)
        let build = (rest - peak) / 2
        let base = rest - peak - build
        return Array(repeating: .base, count: base) + Array(repeating: .build, count: build)
            + Array(repeating: .peak, count: peak) + Array(repeating: .taper, count: taper) + [.race]
    }

    static func startingLoad(assessment a: FitnessAssessment, goal: TrainingGoal) -> (km: Double, long: Double) {
        let minimum = Double(goal.runsPerWeek) * 3.5
        let hasData = !a.has(.start)
        let km = hasData ? max(minimum, a.weeklyKmLast4, a.weeklyKmLast12 * 0.9) : minimum
        let long = hasData ? max(4, min(a.longestRunKm, peakLong(goal))) : 4
        return (km, long)
    }

    static func peakKm(goal: TrainingGoal, baseline: Double) -> Double {
        let scale: Double
        switch goal.runsPerWeek {
        case ...3: scale = 0.7
        case 4: scale = 0.85
        case 5: scale = 1
        default: scale = 1.12
        }
        return max(goal.distance.peakWeeklyKm * scale, baseline * 1.1)
    }

    static func peakLong(_ goal: TrainingGoal) -> Double {
        goal.distance.peakLongRunKm - (goal.runsPerWeek <= 3 ? 1 : 0)
    }

    static func longStep(_ distance: RaceDistance) -> Double {
        switch distance {
        case .marathon: return 2
        case .half: return 1.5
        default: return 1
        }
    }

    /// Days the runner runs, as days before the long run (0 is the long run).
    static func pattern(runs: Int) -> [Int] {
        switch runs {
        case ...3: return [5, 3, 0]
        case 4: return [5, 4, 2, 0]
        case 5: return [6, 5, 3, 2, 0]
        default: return [6, 5, 4, 2, 1, 0]
        }
    }

    /// The days of `pattern` that hold quality sessions, first one first.
    static func qualityDays(runs: Int) -> [Int] {
        switch runs {
        case ...3: return [5]
        case 4: return [5, 2]
        case 5: return [5, 3]
        default: return [5, 2]
        }
    }

    // MARK: Weeks

    static func buildWeeks(goal: TrainingGoal, assessment: FitnessAssessment, paces: TrainingPaces, starts: [Date], phases: [PlanPhase],
                           from startIndex: Int, baselineKm: Double, baselineLong: Double, rampKm: Bool, rampLong: Bool,
                           peakSoFarKm: Double, peakSoFarLong: Double, earliest: Date, calendar: Calendar) -> [PlanWeek] {
        let cautious = assessment.has(.consistency) || assessment.has(.volume) || assessment.has(.start)
        let ramp = cautious ? 0.06 : 0.08
        let maxKm = peakKm(goal: goal, baseline: baselineKm)
        let maxLong = max(peakLong(goal), min(baselineLong, peakLong(goal) + 2))
        let step = longStep(goal.distance) + (assessment.has(.endurance) ? 0.5 : 0)

        var levelKm = baselineKm, levelLong = baselineLong
        var topKm = peakSoFarKm, topLong = peakSoFarLong
        var weeks: [PlanWeek] = []
        let firstDay = calendar.startOfDay(for: earliest)

        for index in startIndex..<starts.count {
            let phase = phases[index]
            let number = index + 1
            let recovery = [PlanPhase.base, .build, .peak].contains(phase) && number % 4 == 0 && index > 0
            var km: Double, long: Double
            switch phase {
            case .base, .build, .peak:
                if recovery {
                    km = levelKm * 0.8
                    long = levelLong * 0.75
                } else {
                    if index > startIndex || rampKm { levelKm = min(maxKm, levelKm * (1 + ramp)) }
                    if index > startIndex || rampLong { levelLong = min(maxLong, levelLong + step) }
                    km = levelKm
                    long = levelLong
                }
                topKm = max(topKm, levelKm)
                topLong = max(topLong, levelLong)
            case .taper:
                let taperIndex = phases[..<index].filter { $0 == .taper }.count
                km = topKm * (taperIndex == 0 ? 0.75 : 0.6)
                long = topLong * (taperIndex == 0 ? 0.7 : 0.55)
            case .race:
                km = topKm * 0.4
                long = 0
            }
            // A long run of more than half the week is lopsided for low-volume runners.
            if phase != .race { long = min(long, max(km * 0.5, 5)) }

            let phaseWeeks = phases.enumerated().filter { $0.element == phase }.map(\.offset)
            let progress = phaseWeeks.count > 1 ? Double((phaseWeeks.firstIndex(of: index) ?? 0)) / Double(phaseWeeks.count - 1) : 1

            var sessions = sessionsForWeek(goal: goal, assessment: assessment, paces: paces, start: starts[index], phase: phase,
                                           number: number, recovery: recovery, progress: progress, km: km, long: long, calendar: calendar)
            sessions.removeAll { $0.date < firstDay }
            weeks.append(PlanWeek(number: number, startDate: starts[index], phase: phase, isRecoveryWeek: recovery, sessions: sessions))
        }
        return weeks
    }

    static func sessionsForWeek(goal: TrainingGoal, assessment: FitnessAssessment, paces: TrainingPaces, start: Date, phase: PlanPhase,
                                number: Int, recovery: Bool, progress: Double, km: Double, long: Double, calendar: Calendar) -> [PlannedSession] {
        let longIndex = (goal.longRunWeekday - calendar.firstWeekday + 7) % 7
        let date = { (daysBeforeLong: Int) -> Date in
            let offset = (longIndex - daysBeforeLong + 7) % 7
            let day = calendar.date(byAdding: .day, value: offset, to: start) ?? start
            return calendar.startOfDay(for: day)
        }
        let days = pattern(runs: goal.runsPerWeek)
        let qualitySlots = qualityDays(runs: goal.runsPerWeek)

        if phase == .race {
            return raceWeek(goal: goal, paces: paces, start: start, days: days.map(date), qualityDay: date(qualitySlots[0]), km: km, calendar: calendar)
        }

        var qualityCount: Int
        switch phase {
        case .base: qualityCount = 0
        case .build, .peak: qualityCount = goal.runsPerWeek >= 5 && !assessment.has(.start) ? 2 : 1
        default: qualityCount = 1
        }
        if recovery { qualityCount = min(qualityCount, 1) }

        var sessions: [PlannedSession] = []
        sessions.append(longRun(goal: goal, paces: paces, phase: phase, recovery: recovery, km: long, date: date(0)))

        var qualityKm = 0.0
        for q in 0..<qualityCount {
            let session = quality(goal: goal, paces: paces, phase: phase, slot: q, number: number, progress: progress, recovery: recovery, date: date(qualitySlots[q]))
            qualityKm += session.distanceKm
            sessions.append(session)
        }

        let easyDays = days.filter { $0 != 0 && !qualitySlots.prefix(qualityCount).contains($0) }
        let easyTotal = max(0, km - long - qualityKm)
        let easyEach = round(min(max(easyTotal / Double(max(1, easyDays.count)), 3), max(4, long * 0.8)))
        // Strides once a week keep the legs quick without making it a hard day.
        let stridesDay = (phase == .base || assessment.has(.speed)) && !(phase == .base && number == 1) ? easyDays.last : nil
        for day in easyDays {
            if day == stridesDay {
                sessions.append(strides(paces: paces, km: easyEach, date: date(day)))
            } else {
                sessions.append(easy(paces: paces, km: easyEach, date: date(day), slowDown: assessment.has(.easyEffort)))
            }
        }
        return sessions.sorted { $0.date < $1.date }
    }

    // MARK: Sessions

    static func round(_ km: Double) -> Double { (km * 2).rounded() / 2 }

    static func kmText(_ km: Double) -> String {
        km == km.rounded() ? String(format: "%.0f km", km) : String(format: "%.1f km", locale: Locale.current, km)
    }

    static func easy(paces: TrainingPaces, km: Double, date: Date, slowDown: Bool = false) -> PlannedSession {
        let purpose = slowDown
            ? L10n.tr("Truly easy: slow enough to talk in full sentences. Your easy runs have been too hard, so let this one feel almost too slow.")
            : L10n.tr("Easy running builds the engine: more blood vessels, stronger legs, with little fatigue.")
        return PlannedSession(date: date, kind: .easy, title: L10n.tr("Easy run"),
                              summary: L10n.tr("%@ easy · %@ /km", "\(kmText(km))", "\(paces.easy.formatted)"), purpose: purpose, distanceKm: km,
                              steps: [WorkoutStep(id: 0, kind: .run, label: L10n.tr("Easy"), meters: km * 1000, pace: paces.easy)])
    }

    static func strides(paces: TrainingPaces, km: Double, date: Date) -> PlannedSession {
        var steps = [WorkoutStep(id: 0, kind: .run, label: L10n.tr("Easy"), meters: max(1, km - 1) * 1000, pace: paces.easy)]
        for rep in 1...6 {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: L10n.tr("Stride %@ of 6", "\(rep)"), seconds: 20, pace: paces.repetition))
            steps.append(WorkoutStep(id: steps.count, kind: .recover, label: L10n.tr("Walk or jog"), seconds: 60))
        }
        return PlannedSession(date: date, kind: .strides, title: L10n.tr("Easy run + strides"),
                              summary: L10n.tr("%@ easy, then 6 × 20 s quick and relaxed", "\(kmText(km))"),
                              purpose: L10n.tr("Strides are short, fast, relaxed bursts. They teach good form and speed without tiring you out."),
                              distanceKm: km, steps: steps)
    }

    static func longRun(goal: TrainingGoal, paces: TrainingPaces, phase: PlanPhase, recovery: Bool, km: Double, date: Date) -> PlannedSession {
        let km = round(km)
        // In the peak weeks of a half or full marathon, finish some long runs at race pace.
        if phase == .peak, !recovery, goal.distance == .half || goal.distance == .marathon {
            let fast = goal.distance == .marathon ? round(km * 0.3) : 3
            let steps = [
                WorkoutStep(id: 0, kind: .run, label: L10n.tr("Steady"), meters: (km - fast) * 1000, pace: paces.long),
                WorkoutStep(id: 1, kind: .run, label: L10n.tr("Race pace"), meters: fast * 1000, pace: paces.race),
            ]
            return PlannedSession(date: date, kind: .long, title: L10n.tr("Long run, fast finish"),
                                  summary: L10n.tr("%@, the last %@ at race pace %@ /km", "\(kmText(km))", "\(kmText(fast))", "\(paces.race.formatted)"),
                                  purpose: L10n.tr("Running race pace on tired legs is the closest thing to race day. It teaches pacing and fuelling."),
                                  distanceKm: km, steps: steps)
        }
        return PlannedSession(date: date, kind: .long, title: L10n.tr("Long run"),
                              summary: L10n.tr("%@ steady · %@ /km", "\(kmText(km))", "\(paces.long.formatted)"),
                              purpose: L10n.tr("The long run builds endurance: the ability to keep going. Keep it relaxed; the distance does the work."),
                              distanceKm: km, steps: [WorkoutStep(id: 0, kind: .run, label: L10n.tr("Steady"), meters: km * 1000, pace: paces.long)])
    }

    static func quality(goal: TrainingGoal, paces: TrainingPaces, phase: PlanPhase, slot: Int, number: Int, progress: Double, recovery: Bool, date: Date) -> PlannedSession {
        let short = goal.distance == .fiveK || goal.distance == .tenK
        let grow = { (from: Double, to: Double) in from + (to - from) * (recovery ? 0 : progress) }
        switch phase {
        case .taper:
            return reps(title: L10n.tr("Race-pace sharpener"), kind: .racePace, count: short ? 4 : 3, meters: short ? 600 : 1000,
                        pace: paces.race, recover: 90, paces: paces, date: date,
                        purpose: L10n.tr("A short reminder of race pace while the body freshens up."))
        case .peak where slot == 0:
            switch goal.distance {
            case .fiveK:
                return reps(title: L10n.tr("5K intervals"), kind: .intervals, count: Int(grow(4, 6).rounded()), meters: 1000, pace: paces.interval,
                            recover: 150, paces: paces, date: date, purpose: L10n.tr("Kilometer repeats a little faster than 5K pace build the speed you will race at."))
            case .tenK:
                return reps(title: L10n.tr("10K race-pace repeats"), kind: .racePace, count: Int(grow(3, 4).rounded()), meters: 2000, pace: paces.race,
                            recover: 120, paces: paces, date: date, purpose: L10n.tr("Long repeats at goal pace make 10K pace feel familiar."))
            case .half:
                return reps(title: L10n.tr("Half-marathon pace"), kind: .racePace, count: Int(grow(2, 3).rounded()), meters: grow(4000, 3000).rounded(), pace: paces.race,
                            recover: 120, paces: paces, date: date, purpose: L10n.tr("Long stretches at goal pace, so race day feels like something you have done before."))
            case .marathon:
                return tempo(title: L10n.tr("Marathon-pace run"), kind: .racePace, km: round(grow(8, 12)), pace: paces.marathon, paces: paces, date: date,
                             purpose: L10n.tr("A long block at marathon pace trains pacing and the body's fuel economy."))
            }
        case .build where slot == 0 && number % 2 == 0, .peak:
            return tempo(title: L10n.tr("Tempo run"), kind: .tempo, km: round(grow(short ? 2 : 3, short ? 4 : 6)), pace: paces.threshold, paces: paces, date: date,
                         purpose: L10n.tr("Tempo pace is \"comfortably hard\". It raises the speed you can hold for a long time, which is what most races are about."))
        case .build where slot == 0:
            if short {
                return reps(title: L10n.tr("Intervals"), kind: .intervals, count: Int(grow(5, 6).rounded()), meters: grow(800, 1000).rounded(), pace: paces.interval,
                            recover: 120, paces: paces, date: date, purpose: L10n.tr("Hard repeats with jogs in between raise your top-end fitness (VO2max)."))
            }
            return reps(title: L10n.tr("Cruise intervals"), kind: .threshold, count: Int(grow(3, 4).rounded()), meters: grow(1600, 2000).rounded(), pace: paces.threshold,
                        recover: 90, paces: paces, date: date, purpose: L10n.tr("Threshold repeats with short rests: lots of time at a strong pace without a hard toll."))
        default:
            if short {
                return reps(title: L10n.tr("Fast 400s"), kind: .intervals, count: Int(grow(6, 10).rounded()), meters: 400, pace: paces.repetition,
                            recover: 90, paces: paces, date: date, purpose: L10n.tr("Short, fast repeats improve running economy and leg speed."))
            }
            return progression(paces: paces, km: round(grow(6, 10)), date: date)
        }
    }

    static func reps(title: String, kind: SessionKind, count: Int, meters: Double, pace: PaceRange, recover: Double,
                     paces: TrainingPaces, date: Date, purpose: String) -> PlannedSession {
        var steps = [WorkoutStep(id: 0, kind: .warmup, label: L10n.tr("Warm up"), meters: 2000, pace: paces.easy)]
        for rep in 1...max(1, count) {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: L10n.tr("Rep %@ of %@", "\(rep)", "\(count)"), meters: meters, pace: pace))
            if rep < count {
                steps.append(WorkoutStep(id: steps.count, kind: .recover, label: L10n.tr("Jog"), seconds: recover))
            }
        }
        steps.append(WorkoutStep(id: steps.count, kind: .cooldown, label: L10n.tr("Cool down"), meters: 1500, pace: paces.easy))
        let jogKm = Double(count - 1) * recover / paces.easy.slow
        let km = round(3.5 + Double(count) * meters / 1000 + jogKm)
        let repText = meters >= 1000 && meters.truncatingRemainder(dividingBy: 1000) == 0 ? L10n.tr("%@ km", "\(Int(meters / 1000))") : (meters >= 1000 ? String(format: "%.1f km", locale: Locale.current, meters / 1000) : "\(Int(meters)) m")
        return PlannedSession(date: date, kind: kind, title: title,
                              summary: L10n.tr("%@ × %@ at %@ /km, %@ jog between", "\(count)", "\(repText)", "\(pace.formatted)", "\(RunFormat.duration(recover))"),
                              purpose: purpose, distanceKm: km, steps: steps)
    }

    static func tempo(title: String, kind: SessionKind, km: Double, pace: PaceRange, paces: TrainingPaces, date: Date, purpose: String) -> PlannedSession {
        let steps = [
            WorkoutStep(id: 0, kind: .warmup, label: L10n.tr("Warm up"), meters: 2000, pace: paces.easy),
            WorkoutStep(id: 1, kind: .run, label: title, meters: km * 1000, pace: pace),
            WorkoutStep(id: 2, kind: .cooldown, label: L10n.tr("Cool down"), meters: 1500, pace: paces.easy),
        ]
        return PlannedSession(date: date, kind: kind, title: title, summary: L10n.tr("%@ at %@ /km, with warm up and cool down", "\(kmText(km))", "\(pace.formatted)"),
                              purpose: purpose, distanceKm: km + 3.5, steps: steps)
    }

    static func progression(paces: TrainingPaces, km: Double, date: Date) -> PlannedSession {
        let fast = max(2, round(km / 4))
        let steps = [
            WorkoutStep(id: 0, kind: .run, label: L10n.tr("Easy"), meters: (km - 2 * fast) * 1000, pace: paces.easy),
            WorkoutStep(id: 1, kind: .run, label: L10n.tr("Steady"), meters: fast * 1000, pace: paces.marathon),
            WorkoutStep(id: 2, kind: .run, label: L10n.tr("Strong"), meters: fast * 1000, pace: paces.threshold),
        ]
        return PlannedSession(date: date, kind: .progression, title: L10n.tr("Progression run"),
                              summary: L10n.tr("%@, getting faster: easy, then %@ steady, %@ strong", "\(kmText(km))", "\(kmText(fast))", "\(kmText(fast))"),
                              purpose: L10n.tr("Finishing faster than you start teaches pacing and builds strength for the end of a race."),
                              distanceKm: km, steps: steps)
    }

    static func raceWeek(goal: TrainingGoal, paces: TrainingPaces, start: Date, days: [Date], qualityDay: Date, km: Double, calendar: Calendar) -> [PlannedSession] {
        let raceDay = calendar.startOfDay(for: goal.raceDate)
        let raceSeconds = goal.targetTime ?? VDOT.raceTime(meters: goal.distance.meters, vdot: paces.vdot)
        var sessions = [PlannedSession(
            date: raceDay, kind: .race, title: L10n.tr("Race day: %@", "\(goal.title)"),
            summary: L10n.tr("%@ · aim for %@ (%@ /km)", "\(goal.distance.name)", "\(RunFormat.duration(raceSeconds))", "\(paces.race.formatted)"),
            purpose: L10n.tr("Start a little slower than goal pace for the first kilometers, settle in, and finish strong. You are ready."),
            distanceKm: goal.distance.meters / 1000,
            steps: [WorkoutStep(id: 0, kind: .run, label: goal.distance.name, meters: goal.distance.meters, pace: paces.race)]
        )]
        let before = days.filter { $0 < raceDay }.sorted()
        guard !before.isEmpty else { return sessions }
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: raceDay) ?? raceDay
        var tuneUpPlaced = false
        for day in before {
            let gap = calendar.dateComponents([.day], from: day, to: raceDay).day ?? 0
            if gap <= 1 && goal.runsPerWeek >= 4 {
                sessions.append(PlannedSession(date: dayBefore, kind: .shakeout, title: L10n.tr("Shakeout"),
                                               summary: L10n.tr("15 minutes very easy, with 3 short strides"),
                                               purpose: L10n.tr("Loosens the legs and calms the nerves. Keep it short."), distanceKm: 2.5,
                                               steps: [WorkoutStep(id: 0, kind: .run, label: L10n.tr("Very easy"), seconds: 900, pace: paces.easy)]))
            } else if gap >= 3 && !tuneUpPlaced {
                tuneUpPlaced = true
                sessions.append(reps(title: L10n.tr("Race tune-up"), kind: .racePace, count: 2, meters: 1000, pace: paces.race, recover: 120,
                                     paces: paces, date: day, purpose: L10n.tr("A small taste of race pace to stay sharp. Nothing more.")))
            } else if gap >= 2 {
                sessions.append(easy(paces: paces, km: round(max(3, min(6, km / 3))), date: day))
            }
        }
        return sessions.sorted { $0.date < $1.date }
    }
}
