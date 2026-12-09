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
    /// About four months of runs: three a week, slowly getting longer and faster.
    static func runs(now: Date) -> [RunSummary] {
        let calendar = Calendar.current
        var runs: [RunSummary] = []
        var index = 0
        for week in 0..<17 where week != 9 {
            let fitness = Double(16 - week) / 16 // 1 for the latest week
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

    /// A loop through a city park whose length matches the run.
    static func route(distanceMeters: Double, duration: Double, start: Date) -> [CLLocation] {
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
