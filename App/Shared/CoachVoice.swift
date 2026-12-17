import Foundation
import RunTrackCore

/// The runner's choices for the coach's voice during a run, kept on the device.
/// The iPhone sends them to the Watch with the plan.
enum CoachVoice {
    private static let optionsKey = "coachVoiceOptions"
    private static let maxHeartRateKey = "maxHeartRate"

    static var options: LiveCoach.Options {
        get {
            guard let data = UserDefaults.standard.data(forKey: optionsKey),
                  let saved = try? JSONDecoder().decode(LiveCoach.Options.self, from: data) else { return LiveCoach.Options() }
            return saved
        }
        set { UserDefaults.standard.set(try? JSONEncoder().encode(newValue), forKey: optionsKey) }
    }

    /// The runner's maximum heart rate, typed in Settings or estimated. 0 means unknown.
    static var maxHeartRate: Double? {
        get {
            let value = UserDefaults.standard.double(forKey: maxHeartRateKey)
            return value >= 120 ? value : nil
        }
        set { UserDefaults.standard.set(newValue ?? 0, forKey: maxHeartRateKey) }
    }
}
