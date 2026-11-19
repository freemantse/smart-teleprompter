import AVFoundation
import Speech

/// Why on-device speech recognition cannot run.
enum SpeechProblem: Equatable, Sendable {
    /// iOS has no recognizer for the language.
    case unsupported
    /// The language's on-device model is not on this iPhone yet.
    case notOnDevice
    /// The recognizer exists but is not available right now.
    case unavailable
}

/// On-device speech recognition fed with the capture session's own audio,
/// so it hears the same microphone the movie records.
final class Listener: @unchecked Sendable {
    private var recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var hints: [String] = []
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var onText: (@Sendable (String, Int) -> Void)?

    /// With no recognizer for `locale`, voice follow is off and `problem` says why. There is no
    /// English fallback: listening in English after 廣東話 was picked would follow nothing.
    init(locale: Locale = Locale.current) {
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    /// Switches the recognition language. Call only between takes.
    func setLocale(_ locale: Locale) {
        lock.lock()
        defer { lock.unlock() }
        stopLocked()
        recognizer = SFSpeechRecognizer(locale: locale)
    }

    /// `text` gets each partial transcript and the utterance number it belongs to.
    /// The number goes up when the recognizer starts a new utterance.
    func bind(text: @escaping @Sendable (String, Int) -> Void) {
        lock.lock()
        onText = text
        lock.unlock()
    }

    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    /// Why voice follow cannot run, or nil when on-device recognition is ready.
    var problem: SpeechProblem? {
        lock.lock()
        let recognizer = recognizer
        lock.unlock()
        guard let recognizer else {
            return .unsupported
        }
        guard recognizer.supportsOnDeviceRecognition else {
            return .notOnDevice
        }
        guard recognizer.isAvailable else {
            return .unavailable
        }
        return nil
    }

    /// Words to listen out for, such as the English words in a Cantonese script.
    /// They bias recognition from the next utterance on.
    func setHints(_ words: [String]) {
        lock.lock()
        hints = words
        lock.unlock()
    }

    /// Starts a new utterance. Audio never leaves the device.
    func begin() {
        guard problem == nil else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        startLocked()
    }

    /// Starts the next utterance after `current` ended on its own, unless listening
    /// stopped or moved on since.
    private func restart(after current: Int) {
        guard problem == nil else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        guard current == generation, request != nil else {
            return
        }
        startLocked()
    }

    private func startLocked() {
        guard let recognizer else {
            return
        }
        stopLocked()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
        request.contextualStrings = hints
        generation += 1
        let current = generation
        self.request = request
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            self?.handle(result, error: error, generation: current)
        }
    }

    func end() {
        lock.lock()
        stopLocked()
        lock.unlock()
    }

    /// Called on the capture audio queue for every audio buffer.
    func append(_ buffer: CMSampleBuffer) {
        lock.lock()
        request?.appendAudioSampleBuffer(buffer)
        lock.unlock()
    }

    private func handle(_ result: SFSpeechRecognitionResult?, error: Error?, generation current: Int) {
        let ended = error != nil || result?.isFinal == true
        lock.lock()
        let live = current == generation && request != nil
        let onText = onText
        lock.unlock()
        guard live else {
            return
        }
        if let result {
            onText?(result.bestTranscription.formattedString, current)
        }
        if ended, error == nil {
            // The recognizer ended this utterance, for example after silence or at its length
            // limit. Start the next one now, so no audio goes to the finished request.
            restart(after: current)
        } else if ended {
            // An error. Wait a moment before trying again, so a lasting error cannot spin.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.restart(after: current)
            }
        }
    }

    /// Ends the current utterance. Its later results are ignored, since the prompt only
    /// moves while rolling.
    private func stopLocked() {
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
    }
}
