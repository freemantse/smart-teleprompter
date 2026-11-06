import AVFoundation
import Speech

/// One recognized word from a finished utterance. `offset` is seconds from the
/// utterance's first audio sample.
struct HeardSegment: Sendable {
    let text: String
    let offset: Double
    let duration: Double
    let confidence: Double
}

/// On-device speech recognition fed with the capture session's own audio,
/// so it hears the same microphone the movie records.
final class Listener: @unchecked Sendable {
    private var recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    /// Presentation time of each utterance's first audio sample, by generation.
    private var firstPTS: [Int: Double] = [:]
    /// Utterances that ended but whose final result has not arrived yet.
    private var finishing: [Int: SFSpeechRecognitionTask] = [:]
    /// Utterances whose final result or error already arrived.
    private var ended: Set<Int> = []
    private var onText: (@Sendable (String, Int) -> Void)?
    private var onWords: (@Sendable (Int, Double, [HeardSegment]) -> Void)?

    init(locale: Locale = Locale.current) {
        recognizer = Self.recognizer(for: locale)
    }

    private static func recognizer(for locale: Locale) -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    }

    /// The recognition language, such as `en-US` or `zh-HK`.
    var localeIdentifier: String {
        lock.lock()
        defer { lock.unlock() }
        return recognizer?.locale.identifier ?? ""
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

    /// `words` gets each finished utterance: its number, the presentation time of its first
    /// audio sample, and its words with timings. It fires even after the utterance was ended
    /// by Pause or Stop, because the final result arrives a moment later.
    func bind(words: @escaping @Sendable (Int, Double, [HeardSegment]) -> Void) {
        lock.lock()
        onWords = words
        lock.unlock()
    }

    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    /// Why voice follow cannot run, or nil when on-device recognition is ready.
    var problem: String? {
        lock.lock()
        let recognizer = recognizer
        lock.unlock()
        guard let recognizer else {
            return "Speech recognition does not support this language."
        }
        guard recognizer.supportsOnDeviceRecognition else {
            return "On-device speech for \(recognizer.locale.identifier) is not on this iPhone yet. "
                + "Add that language in Settings > General > Keyboard > Keyboards, keep Dictation on, then reopen the app."
        }
        guard recognizer.isAvailable else {
            return "Speech recognition is not available right now."
        }
        return nil
    }

    /// Starts a new utterance. Audio never leaves the device.
    func begin() {
        guard problem == nil else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
        guard let recognizer else {
            return
        }
        stopLocked()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.taskHint = .dictation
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

    /// Runs `then` once every ended utterance has delivered its final words, or after `timeout`.
    func drain(timeout: TimeInterval, then: @escaping @Sendable () -> Void) {
        let deadline = Date().addingTimeInterval(timeout)
        func check() {
            lock.lock()
            let done = finishing.isEmpty
            lock.unlock()
            if done || Date() >= deadline {
                then()
            } else {
                DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.05, execute: check)
            }
        }
        check()
    }

    /// Called on the capture audio queue for every audio buffer.
    func append(_ buffer: CMSampleBuffer) {
        lock.lock()
        if let request {
            if firstPTS[generation] == nil {
                firstPTS[generation] = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            }
            request.appendAudioSampleBuffer(buffer)
        }
        lock.unlock()
    }

    private func handle(_ result: SFSpeechRecognitionResult?, error: Error?, generation current: Int) {
        let ended = error != nil || result?.isFinal == true
        lock.lock()
        let live = current == generation && request != nil
        let onText = onText
        let onWords = onWords
        let start = firstPTS[current]
        if ended {
            finishing[current] = nil
            firstPTS[current] = nil
            self.ended.insert(current)
        }
        lock.unlock()
        if let result, result.isFinal, let start {
            let segments = result.bestTranscription.segments.map {
                HeardSegment(text: $0.substring, offset: $0.timestamp, duration: $0.duration, confidence: Double($0.confidence))
            }
            if !segments.isEmpty {
                onWords?(current, start, segments)
            }
        }
        guard live else {
            return
        }
        if let result {
            onText?(result.bestTranscription.formattedString, current)
        }
        if ended {
            // The recognizer ended this utterance, for example after silence. Keep listening.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self else {
                    return
                }
                self.lock.lock()
                let stillLive = current == self.generation && self.request != nil
                self.lock.unlock()
                if stillLive {
                    self.begin()
                }
            }
        }
    }

    /// Ends the current utterance without throwing away its final result, which carries
    /// the word timings. The task keeps running until that result arrives.
    private func stopLocked() {
        if let task, request != nil, !ended.contains(generation) {
            finishing[generation] = task
        }
        ended = ended.filter { $0 >= generation - 1 }
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
    }
}
