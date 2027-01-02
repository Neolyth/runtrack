import CoreLocation
import Foundation

/// Which way the Watch is pointing, from its compass. Runs only while the map is on the screen.
final class Compass: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// Compass degrees of the top of the Watch, smoothed. Nil without a compass or a usable reading.
    /// It counts on past 360 so the beam never spins the long way round.
    @Published private(set) var heading: Double?

    private let manager = CLLocationManager()
    private var lastChange = Date.distantPast

    override init() {
        super.init()
        manager.delegate = self
        manager.headingFilter = 3
        if WorkoutManager.isDemo { heading = 205 }
    }

    func start() {
        guard !WorkoutManager.isDemo, CLLocationManager.headingAvailable() else { return }
        manager.startUpdatingHeading()
    }

    func stop() {
        guard !WorkoutManager.isDemo else { return }
        manager.stopUpdatingHeading()
        heading = nil
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading new: CLHeading) {
        guard new.headingAccuracy >= 0, new.headingAccuracy <= 60 else { heading = nil; return }
        // Five times a second is plenty, and keeps the map light.
        let now = Date()
        guard now.timeIntervalSince(lastChange) >= 0.2 else { return }
        lastChange = now
        let reading = new.trueHeading >= 0 ? new.trueHeading : new.magneticHeading
        guard let current = heading else { heading = reading; return }
        heading = current + 0.5 * remainder(reading - current, 360)
    }
}
