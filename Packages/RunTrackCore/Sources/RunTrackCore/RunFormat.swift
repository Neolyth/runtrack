import Foundation

/// Display strings for run numbers. Metric only for now.
public enum RunFormat {
    /// "25:07" or "1:02:03".
    public static func duration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// "5.02" for 5020 meters ("5,02" where the decimal mark is a comma).
    public static func kilometers(_ meters: Double) -> String {
        String(format: "%.2f", locale: Locale.current, max(0, meters) / 1000)
    }

    /// "5:15" per kilometer, or a dash when there is no pace yet.
    public static func pace(_ pace: Pace?) -> String {
        pace?.formatted ?? "–:––"
    }
}
