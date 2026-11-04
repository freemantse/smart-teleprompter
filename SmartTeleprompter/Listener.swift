import AVFoundation
import Speech

/// On-device speech recognition fed with the capture session's own audio,
/// so it hears the same microphone the movie records.
final class Listener: @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer?
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var generation = 0
    private var onText: (@Sendable (String, Int) -> Void)?

    init() {
        recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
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
    var problem: String? {
        guard let recognizer else {
            return "Speech recognition does not support this language."
        }
        guard recognizer.supportsOnDeviceRecognition else {
            return "On-device speech recognition is not available for \(recognizer.locale.identifier)."
        }
        guard recognizer.isAvailable else {
            return "Speech recognition is not available right now."
        }
        return nil
    }

    /// Starts a new utterance. Audio never leaves the device.
    func begin() {
        guard let recognizer, problem == nil else {
            return
        }
        lock.lock()
        defer { lock.unlock() }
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

    /// Called on the capture audio queue for every audio buffer.
    func append(_ buffer: CMSampleBuffer) {
        lock.lock()
        request?.appendAudioSampleBuffer(buffer)
        lock.unlock()
    }

    private func handle(_ result: SFSpeechRecognitionResult?, error: Error?, generation current: Int) {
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
        if error != nil || result?.isFinal == true {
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

    private func stopLocked() {
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }
}
