import AVFoundation
import RunTrackCore
#if os(watchOS)
import WatchKit
#else
import UIKit
#endif

/// Speaks route directions and the coach through the earbuds (or the speaker), turning music down
/// while it talks. On the Watch each direction also taps the wrist.
///
/// Speech is made on the device by AVSpeechSynthesizer. It can be held up by the system (a call,
/// earbuds reconnecting, the screen going dark), and then the synthesizer reports nothing: music stays
/// quiet and sentences pile up. So this class keeps the queue itself and hands over one sentence
/// at a time. If a sentence does not start or finish in time, it gives the music back, starts
/// over with a new synthesizer, and drops what is no longer worth hearing.
///
/// Music comes back up only when the audio session is let go after the last sentence. Letting go
/// while the last sound is still playing out can fail, so it happens a moment later, with retries.
final class RouteVoice: NSObject, AVSpeechSynthesizerDelegate {
    private var synthesizer = AVSpeechSynthesizer()
    private var queue = SpeechQueue()
    /// The sentence handed to the synthesizer, until it is finished.
    private var current: (line: SpeechQueue.Line, utterance: AVSpeechUtterance, started: Bool, cut: Bool)?
    /// Fires when the current sentence takes too long to start or to finish.
    private var watchdog: DispatchWorkItem?
    /// Set while waiting to try again after speech was held up.
    private var retry: DispatchWorkItem?
    private var failures = 0
    private var release: DispatchWorkItem?
    private var isActive = false

    /// Whether this synthesizer has spoken yet. Its first sentence may have to load the voice, which
    /// takes several seconds for German, so that one gets more time before it counts as stuck.
    private var hasSpoken = false
    private var startLimit: TimeInterval { hasSpoken ? 5 : 12 }

    /// Makes a word without playing it before the run, so the voice is loaded when the run starts.
    /// Kept afterwards, and kept apart from the one that speaks.
    private var warmer: AVSpeechSynthesizer?
    private var warmedAt: Date?
    /// How long loading took, for the run log.
    private var warmSeconds: Double?

    /// The runner can turn the voice off; taps on the Watch stay.
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "voiceGuidance") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "voiceGuidance") }
    }

    override init() {
        super.init()
        synthesizer.delegate = self
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(interrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        center.addObserver(self, selector: #selector(audioReset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    }

    /// Call when a screen appears from which a run can start. Plays nothing and leaves music alone.
    func warmUp() {
        guard Self.isEnabled else { return }
        onMain {
            if let last = self.warmedAt, Date().timeIntervalSince(last) < 300 { return }
            let began = Date()
            self.warmedAt = began
            self.warmSeconds = nil
            let warmer = AVSpeechSynthesizer()
            self.warmer = warmer
            let utterance = AVSpeechUtterance(string: "1")
            utterance.voice = Self.voice
            utterance.prefersAssistiveTechnologySettings = false
            warmer.write(utterance) { [weak self] _ in
                self?.onMain {
                    if self?.warmSeconds == nil { self?.warmSeconds = Date().timeIntervalSince(began) }
                }
            }
        }
    }

    /// Call when the run starts, while the app is on screen: audio can only be set up then.
    func prepare() {
        setCategory()
        _ = Self.voice
    }

    /// A stuck synthesizer may stay stuck, also for a run started right after, so it is thrown away.
    private func replaceSynthesizer() {
        synthesizer.delegate = nil
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        hasSpoken = false
    }

    private func setCategory() {
        let session = AVAudioSession.sharedInstance()
        #if os(watchOS)
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
        #else
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        #endif
    }

    func announce(_ cue: GuidanceCue) {
        tap(for: cue)
        say([cue.spokenText], source: .route, goodFor: cue.goodFor, urgent: cue.isUrgent, replacing: false)
    }

    /// Lines from the coach (next step, pace, heart rate, splits), worth hearing for `goodFor` seconds.
    /// A new step drops what the coach still had to say about the one before.
    func coach(_ lines: [String], goodFor: TimeInterval = 30, newStep: Bool = false) {
        say(lines, source: .coach, goodFor: goodFor, replacing: newStep)
    }

    private func say(_ texts: [String], source: SpeechQueue.Source, goodFor: TimeInterval, urgent: Bool = false, replacing: Bool) {
        guard Self.isEnabled, !texts.isEmpty else { return }
        onMain {
            let now = Date()
            for text in texts { RunLog.shared.event("say", ["text": text, "queued": self.queue.waiting.count + (self.current == nil ? 0 : 1)]) }
            let dropped = self.queue.add(texts.map { SpeechQueue.Line($0, source: source, added: now, goodFor: goodFor, urgent: urgent) }, replacing: replacing)
            self.logDropped(dropped, why: "new step")
            if self.retry == nil { self.speakNext() }
            self.cutInIfNeeded()
        }
    }

    /// Breaks off the sentence being spoken when a turn cannot wait for its end.
    private func cutInIfNeeded() {
        guard let current, !current.cut, queue.interrupts(current.line) else { return }
        self.current?.cut = true
        RunLog.shared.event("cut", ["text": current.line.text])
        // The synthesizer reports the sentence as cancelled, and then the turn is next.
        watch(for: 1)
        synthesizer.stopSpeaking(at: .immediate)
    }

    func stop() {
        onMain {
            self.queue.clear()
            self.retry?.cancel()
            self.retry = nil
            self.failures = 0
            self.watchdog?.cancel()
            self.current = nil
            self.replaceSynthesizer()
            self.scheduleRelease(after: 0.1)
        }
    }

    // MARK: One sentence at a time

    private func speakNext() {
        guard current == nil else { return }
        let (next, expired) = queue.next(at: Date())
        logDropped(expired, why: "too late")
        guard let line = next else {
            // Let the music come back up once there is nothing more to say.
            scheduleRelease(after: 0.4)
            return
        }
        release?.cancel()
        release = nil
        if !isActive {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
                isActive = true
            } catch {
                RunLog.shared.event("audio", ["error": "activate: \(error.localizedDescription)", "screen": Self.screen])
            }
        }
        let utterance = AVSpeechUtterance(string: line.text)
        utterance.voice = Self.voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.prefersAssistiveTechnologySettings = false
        current = (line, utterance, false, false)
        watch(for: startLimit)
        synthesizer.speak(utterance)
    }

    private func watch(for seconds: TimeInterval) {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let current = self.current else { return }
            self.heldUp(current.started ? "did not finish" : "did not start")
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    /// Speech got stuck. Give the music back, start over with a new synthesizer and try again soon.
    private func heldUp(_ why: String) {
        watchdog?.cancel()
        if var line = current?.line {
            if current?.started == true { line.breaks += 1 }
            queue.putBack(line)
        }
        current = nil
        failures += 1
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portType.rawValue).joined(separator: ", ")
        RunLog.shared.event("audio", ["held": why, "failures": failures, "screen": Self.screen, "output": outputs])
        replaceSynthesizer()
        scheduleRelease(after: 0)
        // Even if letting go fails, the next try must set the audio up again.
        isActive = false

        retry?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.retry = nil
            self?.speakNext()
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + min(10, pow(2, Double(failures - 1))), execute: work)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onMain {
            guard let line = self.current?.line, self.current?.utterance === utterance else { return }
            self.current?.started = true
            self.failures = 0
            let wait = Date().timeIntervalSince(line.added)
            var fields: [String: Any] = ["wait": (wait * 10).rounded() / 10, "screen": Self.screen]
            // For the first sentence: how long loading the voice took beforehand, -1 when it was not done.
            if !self.hasSpoken { fields["warm"] = ((self.warmSeconds ?? -1) * 10).rounded() / 10 }
            self.hasSpoken = true
            RunLog.shared.event("speaking", fields)
            // It was told to stop: the short wait for that stays.
            if self.current?.cut == true { return }
            // Twice as long as the slowest sentence needs.
            self.watch(for: 6 + Double(line.text.count) / 7)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        sentenceEnded(utterance, cancelled: false)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        sentenceEnded(utterance, cancelled: true)
    }

    private func sentenceEnded(_ utterance: AVSpeechUtterance, cancelled: Bool) {
        onMain {
            guard self.current?.utterance === utterance else { return }
            self.watchdog?.cancel()
            // A cut-off coach line is said again if it is still worth it. A cut-off direction is
            // not: the turn that cut in is the newer word.
            if cancelled, self.current?.cut == true, var line = self.current?.line, line.source == .coach {
                line.breaks += 1
                self.queue.putBack(line)
            }
            self.current = nil
            self.speakNext()
        }
    }

    private func logDropped(_ lines: [SpeechQueue.Line], why: String) {
        for line in lines { RunLog.shared.event("dropped", ["text": line.text, "why": why]) }
    }

    /// Whether the app is on screen, for the run log: audio rules differ with the wrist down.
    private static var screen: String {
        // Only read on the main thread, like everything here.
        MainActor.assumeIsolated {
            #if os(watchOS)
            let state = WKApplication.shared().applicationState
            #else
            let state = UIApplication.shared.applicationState
            #endif
            switch state {
            case .active: return "active"
            case .inactive: return "inactive"
            default: return "background"
            }
        }
    }

    // MARK: Interruptions

    /// Something else took the audio (a call, Siri). The system has already switched our session off.
    @objc private func interrupted(_ note: Notification) {
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let began = raw == AVAudioSession.InterruptionType.began.rawValue
        onMain {
            RunLog.shared.event("audio", ["interruption": began ? "began" : "ended"])
            if began {
                self.isActive = false
                if self.current != nil { self.heldUp("interrupted") }
            } else if self.retry != nil {
                self.retry?.cancel()
                self.retry = nil
                self.speakNext()
            }
        }
    }

    /// The system's audio service restarted, so everything has to be set up again.
    @objc private func audioReset() {
        onMain {
            self.isActive = false
            self.setCategory()
            self.heldUp("audio service restarted")
        }
    }

    /// Lets go of the audio session a moment from now, so the last sound has played out,
    /// unless something new is said first. Tries a few times if the system is still busy.
    private func scheduleRelease(after delay: TimeInterval, attempt: Int = 0) {
        release?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.current == nil else { return }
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
