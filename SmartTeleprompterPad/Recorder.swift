import Foundation
import Observation
import TeleprompterCore

@MainActor
@Observable
final class Recorder {
    var draft = ""
    var status: String?
    var peerName: String?
    private(set) var linkUp = false
    private(set) var filming: Filming?
    private(set) var saving = false

    struct Filming: Equatable {
        var script: String
        var fraction: Double
        var phase: LiveTake.Phase
        var markedTime: String?
    }

    var advanceLocked: Bool {
        guard let filming else {
            return true
        }
        return filming.phase == .held || gate == .busy || !linkUp || saving
    }

    var canRecord: Bool {
        link.isReady && live == nil && pending == nil && gate == .ready
    }

    private var live: LiveTake?
    private var pending: SealedTake?
    private var awaitPause = false
    private var gate: Gate = .ready
    private var started = false
    private let link = PhoneLink()

    private enum Gate {
        case ready
        case busy
    }

    func activate() {
        guard !started else {
            return
        }
        started = true
        link.onChange = { [weak self] in
            self?.refresh()
        }
        link.onDisconnect = { [weak self] in
            self?.linkDropped()
        }
        link.onUnsolicitedMedia = { [weak self] time in
            self?.remoteMedia(time)
        }
        link.onFailed = { [weak self] text in
            self?.status = text
        }
        link.start()
    }

    func setDraft(_ text: String) {
        guard live == nil, pending == nil else {
            return
        }
        draft = text
    }

    func begin() async {
        guard gate == .ready, live == nil, pending == nil, link.isReady else {
            return
        }
        gate = .busy
        let id = TakeID(UUID())
        let script = ScriptText(draft)
        do {
            _ = try await link.record(id)
            live = LiveTake.begin(id: id, script: script)
            status = nil
        } catch {
            status = describe(error)
        }
        gate = .ready
        refresh()
    }

    func pause() async {
        guard gate == .ready, let live, live.phase == .rolling else {
            return
        }
        gate = .busy
        refresh()
        do {
            let time = try await link.pause()
            self.live = try live.pause(at: time).get()
            status = nil
        } catch {
            status = describe(error)
        }
        gate = .ready
        refresh()
    }

    func resume() async {
        guard gate == .ready, let live, live.phase == .held else {
            return
        }
        gate = .busy
        refresh()
        do {
            let time = try await link.resume()
            self.live = try live.resume(at: time).get()
            status = nil
        } catch {
            status = describe(error)
        }
        gate = .ready
        refresh()
    }

    func stop() async {
        if let pending {
            guard gate == .ready else {
                return
            }
            gate = .busy
            await write(pending)
            gate = .ready
            refresh()
            return
        }
        guard gate == .ready, let live else {
            return
        }
        gate = .busy
        refresh()
        do {
            let time = try await link.stop()
            let sealed = try live.stop(at: time).get()
            self.live = nil
            self.pending = sealed
            await write(sealed)
        } catch {
            status = describe(error)
        }
        gate = .ready
        refresh()
    }

    func nudge(to value: Double) {
        guard gate == .ready, linkUp, var live, live.phase == .rolling else {
            return
        }
        guard let fraction = try? PromptFraction(value) else {
            return
        }
        guard case .success(let next) = live.nudge(to: fraction) else {
            return
        }
        self.live = next
        refresh()
    }

    private func write(_ sealed: SealedTake) async {
        saving = true
        refresh()
        do {
            try await link.writeSidecar(takeID: sealed.id, bytes: sealed.sidecarData())
            pending = nil
            saving = false
            status = "Saved on the iPhone."
        } catch {
            pending = sealed
            saving = true
            status = "The video is on the iPhone. The sidecar did not save. Tap Stop to try again."
        }
    }

    private func linkDropped() {
        linkUp = false
        peerName = nil
        if live?.phase == .rolling {
            awaitPause = true
        }
        status = "iPhone disconnected. The prompt is locked."
        refresh()
    }

    private func remoteMedia(_ time: MediaTime) {
        linkUp = link.isReady
        guard awaitPause, let live, live.phase == .rolling else {
            refresh()
            return
        }
        switch live.pause(at: time) {
        case .success(let paused):
            self.live = paused
            awaitPause = false
            status = "Paused because the iPhone disconnected."
        case .failure:
            status = "The iPhone's file time did not match this take."
        }
        refresh()
    }

    private func refresh() {
        linkUp = link.isReady
        peerName = link.peerName
        if let live {
            filming = Filming(
                script: live.script.text,
                fraction: live.promptFraction.value,
                phase: live.phase,
                markedTime: live.phase == .held ? clock(live.mediaTime) : nil
            )
            saving = false
        } else if let pending {
            filming = Filming(
                script: pending.script.text,
                fraction: 0,
                phase: .held,
                markedTime: clock(pending.mediaTime)
            )
        } else {
            filming = nil
            saving = false
        }
    }

    private func clock(_ time: MediaTime) -> String {
        let total = time.milliseconds
        let minutes = total / 60_000
        let seconds = (total % 60_000) / 1000
        let tenth = (total % 1000) / 100
        return String(format: "%d:%02d.%d", minutes, seconds, tenth)
    }

    private func describe(_ error: Error) -> String {
        if let fault = error as? TakeFault {
            switch fault {
            case .timeWentBackwards:
                return "The iPhone reported a file time earlier than the take."
            case .mediaMovedWhileHeld:
                return "The iPhone's file time moved while recording was paused."
            case .nudgeWhileHeld:
                return "The prompt stays put while recording is paused."
            case .resumeWhileRolling:
                return "Resume arrived while the take was already recording."
            }
        }
        switch error {
        case LinkError.notConnected:
            return "The iPhone is not connected."
        case LinkError.timedOut:
            return "The iPhone did not answer."
        case LinkError.unexpectedReply:
            return "The iPhone sent a reply this screen did not understand."
        case LinkError.remote(let text):
            return text
        default:
            return "The take could not continue."
        }
    }
}
