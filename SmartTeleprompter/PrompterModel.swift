import AVFoundation
import SwiftUI
import TeleprompterCore
import UIKit

/// Runs one take on this device: the phase, the prompt cursor, and the camera.
@MainActor
final class PrompterModel: ObservableObject {
    @Published private(set) var phase = SessionPhase.idle
    @Published private(set) var cursor = 0
    @Published private(set) var status = "Starting the camera."
    @Published private(set) var script: Script
    @Published private(set) var cameraReady = false

    let capture = Capture()
    let preview = AVCaptureVideoPreviewLayer()
    private let rotation = Rotation()
    private var pace = PaceScroller()
    private var ticker: Timer?
    private var lastTick: TimeInterval?

    private static let scriptKey = "script"

    init() {
        script = Script(UserDefaults.standard.string(forKey: Self.scriptKey) ?? Script.placeholder)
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
    }

    func prepare() async {
        let result = await capture.prepare()
        if let camera = result.camera {
            rotation.track(camera, preview: preview)
            cameraReady = true
            status = "Ready"
        } else {
            cameraReady = false
            status = result.problem ?? "The camera is not ready."
        }
        startTicker()
    }

    func setScript(_ text: String) {
        guard phase == .idle else {
            return
        }
        script = Script(text)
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
        }
        phase = next
        lastTick = nil
        status = next.label
        UIApplication.shared.isIdleTimerDisabled = next != .idle
        if next == .idle {
            cursor = 0
        }
        capture.follow(next, angle: rotation.captureAngle)
    }

    /// The movie ended without Stop, for example on a full disk or an interruption.
    private func endTake() {
        guard phase != .idle else {
            return
        }
        phase = .idle
        cursor = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// A tap on an overlay line. Moves the prompt there, unless the take is paused.
    func jump(toLine index: Int) {
        guard phase != .paused, script.lines.indices.contains(index) else {
            return
        }
        cursor = script.lines[index].start
        pace.reset()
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
        guard phase.promptRuns, let lastTick else {
            return
        }
        let next = pace.advance(cursor, by: now - lastTick, in: script)
        if next != cursor {
            cursor = next
        }
    }
}
