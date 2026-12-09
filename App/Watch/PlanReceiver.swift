import Foundation
import RunTrackCore
import WatchConnectivity

/// Keeps the next two weeks of the training plan, sent by the iPhone. It is stored on
/// the Watch, so it is there on a run without the phone.
final class PlanReceiver: NSObject, ObservableObject, WCSessionDelegate {
    @Published private(set) var plan: WatchPlan?
    private static let storageKey = "watchPlan"

    override init() {
        super.init()
        if WorkoutManager.isDemo {
            plan = Self.demoPlan()
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.storageKey) {
            plan = Self.decode(data)
        }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var todaysSession: PlannedSession? { plan?.session(on: Date()) }
    var nextSession: PlannedSession? { plan?.next(after: Date()) }

    private func apply(_ context: [String: Any]) {
        guard let data = context["plan"] as? Data else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
        let decoded = data.isEmpty ? nil : Self.decode(data)
        DispatchQueue.main.async { self.plan = decoded }
    }

    private static func decode(_ data: Data) -> WatchPlan? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WatchPlan.self, from: data)
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        apply(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        apply(applicationContext)
    }

    /// Cruise intervals today, for screenshots.
    static func demoPlan() -> WatchPlan {
        let today = Calendar.current.startOfDay(for: Date())
        let easy = PaceRange(fast: 342, slow: 380)
        let threshold = PaceRange(around: 296)
        var steps = [WorkoutStep(id: 0, kind: .warmup, label: "Warm up", meters: 2000, pace: easy)]
        for rep in 1...3 {
            steps.append(WorkoutStep(id: steps.count, kind: .run, label: "Rep \(rep) of 3", meters: 1600, pace: threshold))
            if rep < 3 { steps.append(WorkoutStep(id: steps.count, kind: .recover, label: "Jog", seconds: 90)) }
        }
        steps.append(WorkoutStep(id: steps.count, kind: .cooldown, label: "Cool down", meters: 1500, pace: easy))
        let session = PlannedSession(date: today, kind: .threshold, title: "Cruise intervals",
                                     summary: "3 × 1.6 km at 4:51–5:01 /km, 1:30 jog between",
                                     purpose: "", distanceKm: 9, steps: steps)
        return WatchPlan(goalTitle: "City Half Marathon", raceDate: today.addingTimeInterval(150 * 86_400), sessions: [session])
    }
}
