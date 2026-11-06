import AVFoundation
import OSLog
import TeleprompterCore

/// The shared audio session: which microphone the movie and the recognizer hear.
enum AudioRouting {
    static let log = Logger(subsystem: "app.smartteleprompter", category: "audio")

    /// Sets the session up for video recording with external mics allowed,
    /// then prefers a connected external mic. Returns a problem, or nil.
    static func configure() -> String? {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playAndRecord,
                mode: .videoRecording,
                options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker]
            )
            try session.setActive(true)
        } catch {
            log.error("Audio session setup failed: \(error.localizedDescription, privacy: .public)")
            return error.localizedDescription
        }
        preferExternal()
        return nil
    }

    /// Routes from the best available input: a DJI or other external mic before the built-in one.
    static func preferExternal() {
        let session = AVAudioSession.sharedInstance()
        let ports = session.availableInputs ?? []
        let inputs = ports.map(input)
        guard
            let best = AudioInput.preferred(inputs),
            let index = inputs.firstIndex(of: best)
        else {
            return
        }
        do {
            try session.setPreferredInput(ports[index])
        } catch {
            log.error("Could not prefer \(best.label, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The input iOS is recording from right now.
    static var current: AudioInput? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first.map(input)
    }

    static func input(_ port: AVAudioSessionPortDescription) -> AudioInput {
        AudioInput(name: port.portName, port: port.portType.rawValue, kind: kind(port.portType))
    }

    private static func kind(_ type: AVAudioSession.Port) -> InputKind {
        switch type {
        case .usbAudio:
            .usb
        case .headsetMic:
            .wired
        case .lineIn:
            .lineIn
        case .bluetoothHFP:
            .bluetooth
        case .builtInMic:
            .builtIn
        default:
            .other
        }
    }
}
