import CoreLocation
import Foundation
import RunTrackCore

/// How the app was launched. Demo mode shows made-up runs and never asks for
/// permissions, so screenshots can be taken on a simulator with no data.
/// Start it with the launch arguments `-demo YES` and optionally `-screen <name>`.
enum AppMode {
    static let isDemo = UserDefaults.standard.bool(forKey: "demo")
    static let screen = UserDefaults.standard.string(forKey: "screen") ?? ""
}

enum DemoData {
    /// The Progress tab for a runner whose plan has them on easy runs after a faster summer.
    static var showsEasyPlan: Bool { AppMode.screen == "progress-coach" || AppMode.screen == "progress-coach-pace" }
    private static let easyPlanDays = 37

    /// Fast runs until the plan started, then every planned session at an easy pace.
    private static func easyPlanRuns(now: Date, plan: TrainingPlan?) -> [RunSummary] {
        let calendar = Calendar.current
        var runs: [RunSummary] = []
        func add(_ day: Date, km: Double, pace: Double, heart: Double) {
            guard let start = calendar.date(bySettingHour: 7, minute: 20, second: 0, of: day), start <= now else { return }
            let wobble = sin(Double(runs.count) * 1.7)
            runs.append(RunSummary(id: UUID(uuidString: String(format: "00000000-0000-0000-0001-%012d", runs.count)) ?? UUID(), startDate: start,
                                   duration: km * (pace + wobble * 4), distanceMeters: km * 1000, averageHeartRate: heart + wobble * 2,
                                   activeEnergyKilocalories: km * 67, sourceName: "Apple Watch"))
        }
        for week in 0..<24 {
            for (day, km, pace, heart) in [(1, 6.0, week < 4 ? 338.0 : 305.0, week < 4 ? 152.0 : 168.0), (3, 8.0, 335.0, 154.0), (5, 11.0, 345.0, 152.0)] {
                if let date = calendar.date(byAdding: .day, value: -(easyPlanDays + week * 7 + day), to: now) { add(date, km: km, pace: pace, heart: heart) }
            }
        }
        for session in plan?.allSessions ?? [] where session.date <= now { add(session.date, km: session.distanceKm, pace: 382, heart: 138) }
        return runs.sorted { $0.startDate > $1.startDate }
    }

    /// About four months of runs: three a week, slowly getting longer and faster.
    static func runs(now: Date) -> [RunSummary] {
        if showsEasyPlan { return easyPlanRuns(now: now, plan: plan(now: now)) }
        let calendar = Calendar.current
        var runs: [RunSummary] = []
        var index = 0
        // The Progress tab also compares with the months before.
        for week in 0..<(AppMode.screen.hasPrefix("progress") ? 30 : 17) where week != 9 {
            let fitness = max(0, Double(16 - week) / 16) // 1 for the latest week
            let plan: [(daysAgo: Int, hour: Int, minute: Int, km: Double, pace: Double, watch: Bool)] = [
                (0, 7, 12, 5.1, 338, true),
                (2, 18, 41, 8.3, 322, true),
                (4, 9, 5, 12.6, 351, false),
            ]
            for item in plan {
                index += 1
                guard let day = calendar.date(byAdding: .day, value: -(week * 7 + item.daysAgo), to: now),
                      let start = calendar.date(bySettingHour: item.hour, minute: item.minute, second: 0, of: day),
                      start <= now else { continue }
                let wobble = sin(Double(index) * 1.7)
                let km = item.km * (0.72 + 0.28 * fitness) + wobble * 0.4
                let pace = item.pace + (1 - fitness) * 24 + wobble * 5
                runs.append(RunSummary(
                    id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", index)) ?? UUID(),
                    startDate: start,
                    duration: km * pace,
                    distanceMeters: km * 1000,
                    averageHeartRate: 146 + wobble * 6 + (item.km < 6 ? 8 : 0),
                    activeEnergyKilocalories: km * 67,
                    sourceName: item.watch ? "Apple Watch" : "RunTrack"
                ))
            }
        }
        return runs.sorted { $0.startDate > $1.startDate }
    }

    /// A half-marathon plan started nine days ago, already adapted once.
    static func plan(now: Date) -> TrainingPlan {
        let calendar = Calendar.current
        let history = showsEasyPlan ? easyPlanRuns(now: now, plan: nil) : runs(now: now)
        let start = calendar.date(byAdding: .day, value: showsEasyPlan ? -easyPlanDays : -9, to: now) ?? now
        // A Sunday about 22 weeks away.
        var race = calendar.date(byAdding: .weekOfYear, value: 22, to: now) ?? now
        while calendar.component(.weekday, from: race) != 1 {
            race = calendar.date(byAdding: .day, value: 1, to: race) ?? race
        }
        race = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: race) ?? race
        let goal = TrainingGoal(distance: .half, raceDate: race, targetTime: 6900, runsPerWeek: 4, longRunWeekday: 1, raceName: String(localized: "City Half Marathon"))
        let calibration = PlanCalibration(weeklyKm: 23, longestRunKm: 11.5, vdot: 0, dataIssues: [
            String(localized: "The 3 km on a Saturday at 11:40 per km looks like a walk, so it does not count as training."),
        ])
        var plan = PlanGenerator.makePlan(goal: goal, runs: history.filter { $0.startDate < start }, now: start,
                                          duplicatesMerged: 6, calibration: calibration)
        if showsEasyPlan { return plan }
        plan = PlanGenerator.adapt(plan, runs: history, now: now)
        if let last = history.first {
            plan.lastRunFeedback = RunFeedback(runID: last.id, date: now.addingTimeInterval(-3600), text: String(localized: """
            Nice and controlled: your heart rate stayed in the easy zone the whole way, which is exactly what this \
            week is for. You ran 1.5 km more than planned, so Thursday's easy run is now 5 km instead of 6.5 km.
            """))
        }
        plan.coachNote = String(localized: """
        You're in a good place for this: 22 weeks out, running three times a week, about 23 km, and very consistent. \
        Your recent 8 km runs point to roughly 2:00 for a half today, so 1:55 is a fair, honest stretch.

        What to build on: your long runs are already over 11 km, and you haven't missed a week in months.

        What we'll work on: your easy runs sit at almost the same heart rate as your faster ones. The first weeks keep \
        most runs genuinely easy, add a fourth short run, and introduce strides, so the faster sessions in the build phase \
        have something to stand on.

        This week: let Tuesday's easy run feel almost too slow. If you can't chat, slow down.
        """)
        return plan
    }

    /// Easy kilometers in the hills with six strides at the end, like in a base week.
    static func strides(start: Date) -> (steps: [RecordedStep], track: [CLLocation], meters: Double, seconds: Double) {
        var guide = SessionGuide(steps: SessionBuilder.expand([
            StepBlock(steps: [WorkoutStep(id: 0, kind: .run, label: String(localized: "Easy"), meters: 3600, pace: PaceRange(fast: 440, slow: 490))]),
            StepBlock(repeats: 6, steps: [
                WorkoutStep(id: 0, kind: .run, label: String(localized: "Stride"), seconds: 20, pace: PaceRange(around: 265)),
                WorkoutStep(id: 0, kind: .recover, label: String(localized: "Jog"), seconds: 60),
            ], skipLastRecovery: false),
        ]))
        let paces: [Double] = [292, 281, 268, 272, 249, 243]
        var meters = 0.0, seconds = 0.0
        var track: [CLLocation] = []
        while let step = guide.current {
            let pace: Double
            switch step.kind {
            case .recover: pace = 590 + 40 * sin(seconds / 9)
            case .run where guide.repeatPosition != nil: pace = paces[(guide.repeatPosition?.rep ?? 1) - 1]
            default: pace = 468 + 14 * sin(seconds / 47) + 10 * sin(seconds / 19)
            }
            // A round loop, down into a valley and up again.
            let angle: Double = meters / 4700 * 2 * Double.pi, radius: Double = 4700 / (2 * Double.pi)
            track.append(CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: 52.5139 + radius * cos(angle) / 111_195,
                                                   longitude: 13.3570 + radius * sin(angle) / (111_195 * cos(52.5139 * .pi / 180))),
                altitude: 52 + 14 * cos(angle) + 2 * sin(angle * 5), horizontalAccuracy: 5, verticalAccuracy: 4,
                timestamp: start.addingTimeInterval(seconds)
            ))
            seconds += 1
            meters += 1000 / pace
            guide.update(elapsed: seconds, meters: meters, at: start.addingTimeInterval(seconds))
        }
        return (guide.recorded, track, meters, seconds)
    }

    static let chat: [CoachMessage] = [
        CoachMessage(role: .user, text: String(localized: "My legs feel heavy after Sunday's long run. Should I still do today's run?")),
        CoachMessage(role: .assistant, text: String(localized: """
        Heavy legs two days after your longest run in weeks is normal, and a good sign the long run did its job.

        Do today's run, but make it truly easy: start at 6:30 /km or slower and only speed up if the legs loosen. \
        If they still feel heavy after 15 minutes, cut it to 4 km and call it a win.

        Real warning signs are different: sharp or one-sided pain, or pain that gets worse as you run. If that happens, stop and rest.
        """), noted: [String(localized: "Heavy legs after the long run")]),
    ]

    static func memory(now: Date) -> [CoachNote] {
        let day = { (ago: Int) in Calendar.current.date(byAdding: .day, value: -ago, to: now) ?? now }
        return [
            CoachNote(kind: .illness, text: String(localized: "Cold"), from: day(24), until: day(18), notedAt: day(23)),
            CoachNote(kind: .injury, text: String(localized: "Left knee sore on downhills"), from: day(9), notedAt: day(8)),
            CoachNote(kind: .preference, text: String(localized: "Likes to run early in the morning"), notedAt: day(12)),
        ]
    }

    /// A loop through a city park whose length matches the run.
    static func route(distanceMeters: Double, duration: Double, start: Date) -> [CLLocation] {
        if AppMode.screen == "replay-3d" { return valleyRoute(distanceMeters: distanceMeters, duration: duration, start: start) }
        let center = CLLocationCoordinate2D(latitude: 52.5139, longitude: 13.3570)
        let count = max(40, Int(distanceMeters / 10))
        let shape: (Double) -> Double = { 1 + 0.22 * sin(3 * $0) + 0.12 * cos(5 * $0 + 1) }
        // The wobble makes the outline longer than a circle of the same radius: correct for it.
        let radius = distanceMeters / (2 * .pi) / 1.19
        return (0...count).map { step in
            let fraction = Double(step) / Double(count)
            let angle = fraction * 2 * .pi
            let r = radius * shape(angle)
            let latitude = center.latitude + r * cos(angle) / 111_195
            let longitude = center.longitude + r * sin(angle) / (111_195 * cos(center.latitude * .pi / 180))
            return CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                altitude: 38 + 7 * sin(angle * 2) + 3 * cos(angle * 5),
                horizontalAccuracy: 5,
                verticalAccuracy: 4,
                timestamp: start.addingTimeInterval(duration * fraction)
            )
        }
    }

    /// The river valley east of Heidelberg: latitude, longitude and height of the ground.
    private static let valley: [(Double, Double, Double)] = [
        (49.4035, 8.7788, 110), (49.4050, 8.7789, 110), (49.4065, 8.7790, 110), (49.4080, 8.7775, 110),
        (49.4095, 8.7760, 114), (49.4108, 8.7748, 112), (49.4120, 8.7735, 115), (49.4130, 8.7713, 119),
        (49.4140, 8.7690, 116), (49.4147, 8.7665, 114), (49.4155, 8.7640, 109), (49.4162, 8.7607, 109),
        (49.4168, 8.7575, 109), (49.4167, 8.7553, 109), (49.4165, 8.7530, 109), (49.4162, 8.7503, 108),
        (49.4160, 8.7475, 108), (49.4162, 8.7453, 108), (49.4165, 8.7430, 107), (49.4172, 8.7410, 107),
        (49.4180, 8.7390, 107), (49.4186, 8.7370, 109), (49.4192, 8.7350, 112), (49.4190, 8.7323, 107),
        (49.4187, 8.7297, 107), (49.4185, 8.7270, 107), (49.4177, 8.7243, 107), (49.4168, 8.7217, 106),
        (49.4160, 8.7190, 107),
    ]

    /// Out and back along a winding valley, for the 3D replay: there are hills, and much of the
    /// way is out of sight or far away at the start.
    private static func valleyRoute(distanceMeters: Double, duration: Double, start: Date) -> [CLLocation] {
        let places = valley.map { CLLocation(coordinate: CLLocationCoordinate2D(latitude: $0.0, longitude: $0.1), altitude: $0.2, horizontalAccuracy: 5, verticalAccuracy: 4, timestamp: start) }
        var lengths = [0.0]
        for (a, b) in zip(places, places.dropFirst()) { lengths.append(lengths[lengths.count - 1] + b.distance(from: a)) }
        let count = max(40, Int(distanceMeters / 10))
        return (0...count).map { step in
            let run = distanceMeters * Double(step) / Double(count)
            let along = min(run, distanceMeters - run)
            let i = min(lengths.lastIndex { $0 <= along } ?? 0, places.count - 2)
            let share = min(1, (along - lengths[i]) / (lengths[i + 1] - lengths[i]))
            func between(_ a: Double, _ b: Double) -> Double { a + (b - a) * share }
            // GPS is never quite on the path, nor quite at the right height.
            let drift = 4 * sin(run / 70) + 2 * sin(run / 23)
            return CLLocation(
                coordinate: CLLocationCoordinate2D(latitude: between(valley[i].0, valley[i + 1].0) + drift / 111_195,
                                                   longitude: between(valley[i].1, valley[i + 1].1)),
                altitude: between(valley[i].2, valley[i + 1].2) + 6 + 3 * sin(run / 400),
                horizontalAccuracy: 5,
                verticalAccuracy: 4,
                timestamp: start.addingTimeInterval(duration * Double(step) / Double(count))
            )
        }
    }

    static func heartRates(duration: Double, start: Date, average: Double) -> [HeartRateSample] {
        stride(from: 0.0, through: duration, by: 5).map { t in
            let warmup = 1 - exp(-t / 150)
            let bpm = average - 22 + 26 * warmup + 5 * sin(t / 80) + 2 * sin(t / 13)
            return HeartRateSample(timestamp: start.addingTimeInterval(t), beatsPerMinute: bpm)
        }
    }
}

extension CLLocation {
    var trackPoint: TrackPoint {
        TrackPoint(timestamp: timestamp, latitude: coordinate.latitude, longitude: coordinate.longitude, altitude: altitude, horizontalAccuracy: horizontalAccuracy)
    }
}
