import Foundation

/// A heart rate reading taken during a run.
public struct HeartRateSample: Equatable, Sendable {
    public let timestamp: Date
    public let beatsPerMinute: Double

    public init(timestamp: Date, beatsPerMinute: Double) {
        self.timestamp = timestamp
        self.beatsPerMinute = beatsPerMinute
    }
}

/// Builds a GPX 1.1 track file, the format used to hand a run to other services.
public enum GPXWriter {
    /// - Parameters:
    ///   - heartRates: sorted by time. Each track point gets the latest reading taken at
    ///     most `maxHeartRateAge` seconds before it, if there is one.
    public static func document(name: String, points: [TrackPoint], heartRates: [HeartRateSample] = [], maxHeartRateAge: Double = 15) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<gpx version=\"1.1\" creator=\"RunTrack\" xmlns=\"http://www.topografix.com/GPX/1/1\" xmlns:gpxtpx=\"http://www.garmin.com/xmlschemas/TrackPointExtension/v1\">",
        ]
        if let first = points.first {
            lines.append("  <metadata><time>\(formatter.string(from: first.timestamp))</time></metadata>")
        }
        lines.append("  <trk>")
        lines.append("    <name>\(escape(name))</name>")
        lines.append("    <type>running</type>")
        lines.append("    <trkseg>")

        var heartIndex = 0
        for point in points {
            // Advance to the last reading that is not later than this point.
            while heartIndex + 1 < heartRates.count, heartRates[heartIndex + 1].timestamp <= point.timestamp {
                heartIndex += 1
            }
            var heartRate: Int?
            if heartIndex < heartRates.count {
                let age = point.timestamp.timeIntervalSince(heartRates[heartIndex].timestamp)
                if age >= 0, age <= maxHeartRateAge {
                    heartRate = Int(heartRates[heartIndex].beatsPerMinute.rounded())
                }
            }
            var line = String(format: "      <trkpt lat=\"%.6f\" lon=\"%.6f\"><ele>%.1f</ele>", point.latitude, point.longitude, point.altitude)
            line += "<time>\(formatter.string(from: point.timestamp))</time>"
            if let heartRate {
                line += "<extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>\(heartRate)</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions>"
            }
            line += "</trkpt>"
            lines.append(line)
        }

        lines.append("    </trkseg>")
        lines.append("  </trk>")
        lines.append("</gpx>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
