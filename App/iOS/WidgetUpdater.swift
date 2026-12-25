import HealthKit
import RunTrackCore
import WidgetKit

/// Keeps the home screen widget up to date: when something changes in the app, and in the
/// background when a new run arrives in Apple Health, for example from the Watch.
@MainActor
final class WidgetUpdater {
    static let shared = WidgetUpdater()

    private let store = HKHealthStore()
    private var observer: HKObserverQuery?

    func update(runs: [RunSummary], plan: TrainingPlan?, weeklyGoalKm: Double) {
        let snapshot = WidgetSnapshot(runs: runs, plan: plan, weeklyGoalKm: weeklyGoalKm, now: Date())
        // iOS limits how often a widget may be redrawn, so only when it has something new.
        if WidgetStore.save(snapshot) {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetStore.kind)
        }
    }

    /// Asks Health to wake the app for new runs. Call it once Health access was asked for, and
    /// at every start after that.
    func watchForNewRuns() {
        guard observer == nil, !AppMode.isDemo, HKHealthStore.isHealthDataAvailable() else { return }
        let query = HKObserverQuery(sampleType: .workoutType(), predicate: HKQuery.predicateForWorkouts(with: .running)) { _, done, error in
            guard error == nil else { return done() }
            Task { @MainActor in
                await WidgetUpdater.shared.updateFromHealth()
                // Tells iOS the work is finished; without it, it stops waking the app.
                done()
            }
        }
        observer = query
        store.execute(query)
        store.enableBackgroundDelivery(for: .workoutType(), frequency: .immediate) { _, error in
            if let error { NSLog("No background updates for the widget: \(error.localizedDescription)") }
        }
    }

    private func updateFromHealth() async {
        // Health cannot be read while the phone is locked. The widget then keeps what it has.
        guard let runs = try? await HealthService.loadRuns(from: store) else { return }
        let goal = UserDefaults.standard.object(forKey: "weeklyGoalKm") as? Double ?? 20
        update(runs: runs, plan: PlanStore.savedPlan, weeklyGoalKm: goal)
    }
}
