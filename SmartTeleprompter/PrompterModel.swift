import AVFoundation
import SwiftUI
import TeleprompterCore
import UIKit

/// How the prompt moves while rolling.
enum FollowMode: Equatable {
    case voice
    case pace(reason: String)
}

/// Runs one take on this device: the phase, the prompt cursor, the camera, and the voice follow.
@MainActor
final class PrompterModel: ObservableObject {
    @Published private(set) var phase = SessionPhase.idle
    @Published private(set) var cursor = 0
    @Published private(set) var status = "Starting the camera."
    @Published private(set) var script: Script
    @Published private(set) var cameraReady = false
    @Published private(set) var mode = FollowMode.pace(reason: "Checking speech recognition.")
    @Published private(set) var holding = false
    @Published private(set) var input: AudioInput?

    let listener: Listener
    let capture: Capture
    let preview = AVCaptureVideoPreviewLayer()
    private let rotation = Rotation()
    private var follower: ScriptFollower
    private var utterance = 0
    private var pace = PaceScroller()
    private var ticker: Timer?
    private var lastTick: TimeInterval?
    private var routeObserver: NSObjectProtocol?

    private static let scriptKey = "script"

    init() {
        let script = Script(UserDefaults.standard.string(forKey: Self.scriptKey) ?? Script.placeholder)
        self.script = script
        follower = ScriptFollower(script: script)
        let listener = Listener()
        self.listener = listener
        capture = Capture(listener: listener)
        preview.session = capture.session
        capture.bind(
            status: { [weak self] text in
                Task { @MainActor in
                    self?.status = text
                }
            },
            ended: { [weak self] in
                Task { @MainActor in
                    self?.endTake()
                }
            }
        )
        listener.bind { [weak self] text, utterance in
            Task { @MainActor in
                self?.hear(text, utterance: utterance)
            }
        }
    }

    var usesVoice: Bool {
        mode == .voice
    }

    func prepare() async {
        guard ticker == nil else {
            return
        }
        let result = await capture.prepare()
        if let camera = result.camera {
            rotation.track(camera, preview: preview)
            cameraReady = true
            status = "Ready"
        } else {
            cameraReady = false
            status = result.problem ?? "The camera is not ready."
        }
        let allowed = await Listener.authorize()
        if !allowed {
            mode = .pace(reason: "Speech recognition is off in Settings.")
        } else if !result.hearsSpeech {
            mode = .pace(reason: "The camera session cannot share its microphone with speech recognition.")
        } else if let problem = listener.problem {
            mode = .pace(reason: problem)
        } else {
            mode = .voice
        }
        refreshRoute(reason: "launch")
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let reason = raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:))
            MainActor.assumeIsolated {
                if reason == .newDeviceAvailable {
                    AudioRouting.preferExternal()
                }
                self?.refreshRoute(reason: "route change \(raw ?? 0)")
            }
        }
        startTicker()
    }

    /// Reads the active microphone, shows it, logs it, and stamps it on the take.
    private func refreshRoute(reason: String) {
        let current = AudioRouting.current
        let name = current.map { "\($0.label) [\($0.port)]" } ?? "none"
        AudioRouting.log.notice("Active input (\(reason, privacy: .public)): \(name, privacy: .public)")
        if current != input {
            input = current
        }
        capture.route(current)
    }

    func setScript(_ text: String) {
        guard phase == .idle else {
            return
        }
        script = Script(text)
        follower = ScriptFollower(script: script)
        cursor = 0
        UserDefaults.standard.set(text, forKey: Self.scriptKey)
    }

    func canSend(_ command: SessionCommand) -> Bool {
        guard phase.apply(command) != phase else {
            return false
        }
        return command != .start || (script.canStart && cameraReady)
    }

    func send(_ command: SessionCommand) {
        let next = phase.apply(command)
        guard next != phase else {
            return
        }
        if command == .start {
            guard script.canStart else {
                status = "Write a script first. Tap Script."
                return
            }
            guard cameraReady else {
                return
            }
            pace.reset()
            follower = ScriptFollower(script: script, cursor: cursor)
            refreshRoute(reason: "start")
        }
        phase = next
        lastTick = nil
        holding = false
        status = next.label
        UIApplication.shared.isIdleTimerDisabled = next != .idle
        capture.follow(next, angle: rotation.captureAngle, script: script, position: cursor)
        listen(next)
        if next == .idle {
            cursor = 0
        }
    }

    /// A tap on an overlay line. Moves the prompt there, unless the take is paused.
    func jump(toLine index: Int) {
        guard phase != .paused, script.lines.indices.contains(index) else {
            return
        }
        let target = script.lines[index].start
        if phase == .recording, target != cursor {
            if usesVoice {
                _ = follower.jump(to: target)
                holding = follower.holding
            }
            let move: FollowMove = target < cursor
                ? .jumpBack(from: cursor, to: target)
                : .advance(from: cursor, to: target)
            capture.note(move, source: .tap, spoken: nil)
        }
        cursor = target
        pace.reset()
    }

    /// The movie ended without Stop, for example on a full disk or an interruption.
    private func endTake() {
        guard phase != .idle else {
            return
        }
        phase = .idle
        cursor = 0
        holding = false
        listen(.idle)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Speech runs only while rolling. Pause stops it, so the prompt cannot move.
    private func listen(_ phase: SessionPhase) {
        guard usesVoice else {
            return
        }
        if phase == .recording {
            follower.resume()
            listener.begin()
        } else {
            listener.end()
        }
    }

    private func hear(_ text: String, utterance: Int) {
        guard phase == .recording, usesVoice else {
            return
        }
        if utterance != self.utterance {
            self.utterance = utterance
            follower.newUtterance()
        }
        if let move = follower.hear(text, at: ProcessInfo.processInfo.systemUptime) {
            apply(move)
        }
    }

    private func apply(_ move: FollowMove) {
        cursor = follower.cursor
        holding = follower.holding
        capture.note(move, source: .speech, spoken: follower.spoken)
    }

    private func startTicker() {
        guard ticker == nil else {
            return
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        defer { lastTick = phase.promptRuns ? now : nil }
        guard phase.promptRuns else {
            return
        }
        if usesVoice {
            if let move = follower.tick(at: now) {
                apply(move)
            }
            return
        }
        guard let lastTick else {
            return
        }
        let next = pace.advance(cursor, by: now - lastTick, in: script)
        if next != cursor {
            capture.note(.advance(from: cursor, to: next), source: .pace, spoken: nil)
            cursor = next
        }
    }
}
