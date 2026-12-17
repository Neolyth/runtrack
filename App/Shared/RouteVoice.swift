import AVFoundation
import RunTrackCore
#if os(watchOS)
import WatchKit
#endif

/// Speaks route directions through the earbuds (or the speaker), turning music down while it talks.
/// On the Watch each cue also taps the wrist.
final class RouteVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()

    /// The runner can turn the voice off; taps on the Watch stay.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "voiceGuidance") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "voiceGuidance") }
    }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    /// Call when the run starts, while the app is on screen: audio can only be set up then.
    func prepare() {
        let session = AVAudioSession.sharedInstance()
        #if os(watchOS)
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        #else
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        #endif
    }

    func announce(_ cue: GuidanceCue) {
        tap(for: cue)
        speak(cue.spokenText)
    }

    /// A line from the coach (next step, pace, heart rate, splits). On the Watch it taps the wrist too.
    func coach(_ text: String) {
        #if os(watchOS)
        WKInterfaceDevice.current().play(.notification)
        #endif
        speak(text)
    }

    func speak(_ text: String) {
        guard Self.isEnabled else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.prefersAssistiveTechnologySettings = false
        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        // Let the music come back up once there is nothing more to say.
        guard !synthesizer.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// A voice in the language the directions are written in (the app's language),
    /// in the runner's own regional variant when there is one.
    private static let voice: AVSpeechSynthesisVoice? = {
        let language = AppLanguage.current
        let preferred = Locale.preferredLanguages.first { $0.hasPrefix(language.rawValue) } ?? language.speechCode
        return AVSpeechSynthesisVoice(language: preferred) ?? AVSpeechSynthesisVoice(language: language.speechCode)
    }()

    private func tap(for cue: GuidanceCue) {
        #if os(watchOS)
        let device = WKInterfaceDevice.current()
        switch cue {
        case let .now(m, _):
            switch m.kind {
            case .left, .sharpLeft, .slightLeft, .keepLeft: device.play(.directionDown)
            default: device.play(.directionUp)
            }
        case .upcoming: device.play(.click)
        case .offRoute, .wrongWay: device.play(.failure)
        case .backOnRoute, .finished: device.play(.success)
        case .started: device.play(.start)
        case .kilometer: device.play(.notification)
        }
        #endif
    }
}
