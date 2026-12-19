import AVFoundation
import RunTrackCore
#if os(watchOS)
import WatchKit
#endif

/// Speaks route directions through the earbuds (or the speaker), turning music down while it talks.
/// On the Watch each cue also taps the wrist.
///
/// Music comes back up only when the audio session is let go after the last sentence. The
/// synthesizer can still report that it is speaking when it says a sentence is finished, and
/// letting go right then can fail while its sound is still playing out, which left music quiet
/// for the rest of the run. So the voice counts its own sentences, lets go a moment after the
/// last one, and tries again if that fails.
final class RouteVoice: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    /// Sentences handed to the synthesizer and not yet finished or cancelled.
    private var pending = 0
    private var release: DispatchWorkItem?
    private var isActive = false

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
        onMain {
            self.release?.cancel()
            self.release = nil
            if !self.isActive {
                do {
                    try AVAudioSession.sharedInstance().setActive(true)
                    self.isActive = true
                } catch {
                    RunLog.shared.event("audio", ["error": "activate: \(error.localizedDescription)"])
                }
            }
            RunLog.shared.event("say", ["text": text, "queued": self.pending])
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = Self.voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate
            utterance.prefersAssistiveTechnologySettings = false
            self.pending += 1
            self.synthesizer.speak(utterance)
        }
    }

    func stop() {
        onMain {
            self.synthesizer.stopSpeaking(at: .immediate)
            self.pending = 0
            self.scheduleRelease(after: 0.1)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        sentenceEnded()
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        sentenceEnded()
    }

    private func sentenceEnded() {
        onMain {
            self.pending = max(0, self.pending - 1)
            // Let the music come back up once there is nothing more to say.
            if self.pending == 0 { self.scheduleRelease(after: 0.4) }
        }
    }

    /// Lets go of the audio session a moment from now, so the last sound has played out,
    /// unless something new is said first. Tries a few times if the system is still busy.
    private func scheduleRelease(after delay: TimeInterval, attempt: Int = 0) {
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pending == 0 else { return }
            do {
                try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
                self.isActive = false
                self.release = nil
                RunLog.shared.event("audio", ["released": true, "attempt": attempt])
            } catch {
                RunLog.shared.event("audio", ["error": "release: \(error.localizedDescription)", "attempt": attempt])
                if attempt < 5 { self.scheduleRelease(after: 0.5, attempt: attempt + 1) }
            }
        }
        release = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func onMain(_ work: @escaping () -> Void) {
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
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
        case .kilometer, .approach, .rerouted, .routeDirection: device.play(.notification)
        case .freeRunning: device.play(.click)
        }
        #endif
    }
}
