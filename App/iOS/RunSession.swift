import CoreLocation
import Foundation
import RunTrackCore

/// The run being recorded on this iPhone.
@MainActor
final class RunSession: ObservableObject {
    @Published private(set) var tracker = RunTracker()
    @Published private(set) var now = Date()
    @Published private(set) var coordinates: [CLLocationCoordinate2D] = []
    @Published private(set) var locationDenied = false
    @Published private(set) var isSaving = false
    @Published var saveError: String?

    private let location = LocationTracker()
    private var locations: [CLLocation] = []
    private var timer: Timer?

    init() {
        locationDenied = Self.isDenied(location.authorizationStatus)
        location.onLocations = { [weak self] fixes in
            Task { @MainActor in self?.handle(fixes) }
        }
        location.onAuthorizationChange = { [weak self] status in
            Task { @MainActor in self?.locationDenied = Self.isDenied(status) }
        }
    }

    var state: RunTracker.State { tracker.state }
    var elapsed: Double { tracker.elapsed(at: now) }
    var pace: Pace? { tracker.averagePace(at: now) }

    func requestLocationPermission() {
        location.requestPermission()
    }

    func start() {
        tracker = RunTracker()
        locations = []
        coordinates = []
        saveError = nil
        let date = Date()
        now = date
        tracker.start(at: date)
        location.start()
        startTimer()
    }

    func pause() {
        tracker.pause(at: Date())
    }

    func resume() {
        tracker.resume(at: Date())
    }

    /// Stops recording and saves the run to Apple Health.
    func finish(savingTo health: HealthService) async {
        let end = Date()
        now = end
        tracker.finish(at: end)
        location.stop()
        timer?.invalidate()
        timer = nil

        guard let start = tracker.startDate, tracker.distanceMeters > 0 || tracker.elapsed(at: end) >= 60 else {
            // Nothing worth keeping, for example an accidental tap.
            tracker = RunTracker()
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            try await health.saveRun(start: start, end: end, distanceMeters: tracker.distanceMeters, pauses: tracker.pauses, locations: locations)
            await health.reloadRuns()
        } catch {
            saveError = error.localizedDescription
        }
    }

    /// Fills the session with a run in progress, for demo screenshots.
    func loadDemoRun() {
        let end = Date()
        let fixes = DemoData.route(distanceMeters: 6400, duration: 2050, start: end.addingTimeInterval(-2050))
        // Stop two thirds of the way round, so it looks like a run that is still going.
        let done = Array(fixes.prefix(fixes.count * 2 / 3))
        var demo = RunTracker()
        if let first = done.first { demo.start(at: first.timestamp) }
        for fix in done { demo.add(fix.trackPoint) }
        tracker = demo
        locations = done
        coordinates = done.map(\.coordinate)
        now = done.last?.timestamp ?? end
    }

    /// Clears the finished run so a new one can start.
    func reset() {
        tracker = RunTracker()
        coordinates = []
        locations = []
    }

    private func handle(_ fixes: [CLLocation]) {
        for fix in fixes {
            if tracker.add(fix.trackPoint) {
                locations.append(fix)
                coordinates.append(fix.coordinate)
            }
        }
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.now = Date() }
        }
    }

    private static func isDenied(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }
}
