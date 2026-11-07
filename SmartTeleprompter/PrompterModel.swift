import AVFoundation
import SwiftUI
import TeleprompterCore
import UIKit

/// The language the prompt listens for.
enum SpeechLanguage: String, CaseIterable, Identifiable {
    case english
    case cantonese
    case mandarinTraditional
    case mandarinSimplified

    var id: String { rawValue }

    var title: String {
        switch self {
        case .english:
            "English"
        case .cantonese:
            "廣東話"
        case .mandarinTraditional:
            "普通話（繁體）"
        case .mandarinSimplified:
            "普通话（简体）"
        }
    }

    /// A short label for the status panel.
    var short: String {
        switch self {
        case .english:
            "EN"
        case .cantonese:
            "粵"
        case .mandarinTraditional:
            "普 繁"
        case .mandarinSimplified:
            "普 简"
        }
    }

    var locale: Locale {
        switch self {
        case .english:
            let current = Locale.current
            return current.language.languageCode == .english ? current : Locale(identifier: "en-US")
        case .cantonese:
            return Locale(identifier: "zh-HK")
        case .mandarinTraditional:
            return Locale(identifier: "zh-TW")
        case .mandarinSimplified:
            return Locale(identifier: "zh-CN")
        }
    }

    /// The device's first preferred language, mapped to the closest choice.
    static var deviceDefault: SpeechLanguage {
        let id = (Locale.preferredLanguages.first ?? "en").lowercased()
        if id.hasPrefix("yue") || id.hasPrefix("zh-hk") || id.hasPrefix("zh-hant-hk") || id.hasPrefix("zh-mo") {
            return .cantonese
        }
        if id.hasPrefix("zh-hant") || id.hasPrefix("zh-tw") {
            return .mandarinTraditional
        }
        if id.hasPrefix("zh") {
            return .mandarinSimplified
        }
        return .english
    }
}

extension SpeechLanguage {
    /// The language of the app's own text while this one is picked.
    var ui: UILanguage {
        switch self {
        case .english:
            .english
        case .cantonese, .mandarinTraditional:
            .traditional
        case .mandarinSimplified:
            .simplified
        }
    }
}

/// Why the prompt moves at a fixed pace instead of following your voice.
enum PaceReason: Equatable {
    case checking
    case speechOff
    case micNotShared
    case speech(SpeechProblem)
}

/// How the prompt moves while rolling.
enum FollowMode: Equatable {
    case voice
    case pace(PaceReason)
}

/// The status line. Kept as a value so it rewords itself when the language changes.
enum Status: Equatable {
    case startingCamera
    case ready
    case listening(SpeechLanguage)
    case phase(SessionPhase)
    case deletingTake
    case writeScriptFirst
    case openFilesManually
    case capture(CaptureNotice)
}

/// What the app is finishing after a take stopped. Start waits until it is done.
enum Busy: Equatable {
    /// Waiting for the last words, then writing the JSON.
    case saving
    /// The bin: removing the movie.
    case deleting
}

/// Runs one take on this device: the phase, the prompt cursor, the camera, and the voice follow.
@MainActor
final class PrompterModel: ObservableObject {
    @Published private(set) var phase = SessionPhase.idle
    @Published private(set) var cursor = 0
    @Published private(set) var status = Status.startingCamera
    @Published private(set) var script: Script
    @Published private(set) var cameraReady = false
    @Published private(set) var mode = FollowMode.pace(.checking)
    @Published private(set) var holding = false
    @Published private(set) var input: AudioInput?
    /// Whole seconds in the movie so far. Paused time is not counted, as in the saved file.
    @Published private(set) var elapsedSeconds = 0
    /// The take that just finished saving, for the "Saved" toast.
    @Published private(set) var lastSaved: SavedTake?
    /// Set from Stop until the take is saved or deleted, for the "Saving…" toast.
    @Published private(set) var busy: Busy?
    /// Set when the bin finished deleting a take, for the "Take deleted" toast.
    @Published private(set) var lastDeleted: UUID?
    @Published private(set) var language: SpeechLanguage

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
    /// Rolled time before the current stretch, and when the current stretch began.
    private var banked: TimeInterval = 0
    private var rollStart: TimeInterval?
    /// Where the prompt was when Start was tapped, so a deleted take puts it back.
    private var startCursor = 0

    private static let scriptKey = "script"
    private static let languageKey = "speechLanguage"
    private var speechAllowed = false
    private var hearsSpeech = false

    init() {
        let language = UserDefaults.standard.string(forKey: Self.languageKey).flatMap(SpeechLanguage.init(rawValue:))
            ?? .deviceDefault
        self.language = language
        // With no script of your own, the starter script in the app's language.
        let saved = UserDefaults.standard.string(forKey: Self.scriptKey).flatMap { UIText.isStarterScript($0) ? nil : $0 }
        let script = Script(saved ?? UIText.starterScript(language))
        self.script = script
        follower = ScriptFollower(script: script)
        let listener = Listener(locale: language.locale)
        listener.setHints(Self.hints(for: script))
        self.listener = listener
        capture = Capture(listener: listener)
        preview.session = capture.session
        capture.bind(
            status: { [weak self] notice in
                Task { @MainActor in
                    self?.status = .capture(notice)
                    if notice == .deleted {
                        self?.lastDeleted = UUID()
                    }
                }
            },
            ended: { [weak self] in
                Task { @MainActor in
                    self?.endTake()
                }
            },
            settled: { [weak self] take in
                Task { @MainActor in
                    self?.busy = nil
                    if let take {
                        self?.lastSaved = take
                    }
                }
            }
        )
        listener.bind(text: { [weak self] text, utterance in
            Task { @MainActor in
                self?.hear(text, utterance: utterance)
            }
        })
    }

    var usesVoice: Bool {
        mode == .voice
    }

    /// The app's text in the language picked.
    var text: UIText {
        UIText(language.ui)
    }

    /// The script's words with Latin letters, such as the English in a Cantonese script, for the
    /// recognizer to listen out for. Apple suggests no more than 100.
    private static func hints(for script: Script) -> [String] {
        var seen = Set<String>()
        var hints: [String] = []
        for word in script.words {
            let trimmed = word.text.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
            guard
                trimmed.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }),
                seen.insert(trimmed.lowercased()).inserted
            else {
                continue
            }
            hints.append(trimmed)
            if hints.count == 100 {
                break
            }
        }
        return hints
    }

    func prepare() async {
        guard ticker == nil else {
            return
        }
        let result = await capture.prepare()
        if let camera = result.camera {
            rotation.track(camera, preview: preview)
            cameraReady = true
            status = .ready
        } else {
            cameraReady = false
            status = .capture(result.problem ?? .cameraNotReady)
        }
        speechAllowed = await Listener.authorize()
        hearsSpeech = result.hearsSpeech
        refreshMode()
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

    /// Voice follow when speech is allowed, hears the session's mic, and the language is on this device.
    private func refreshMode() {
        if !speechAllowed {
            mode = .pace(.speechOff)
        } else if !hearsSpeech {
            mode = .pace(.micNotShared)
        } else if let problem = listener.problem {
            mode = .pace(.speech(problem))
        } else {
            mode = .voice
        }
    }

    /// Changes the language the prompt listens for. Only between takes, and not while the
    /// last take saves: its final words may still be coming from the current recognizer.
    func setLanguage(_ next: SpeechLanguage) {
        guard phase == .idle, busy == nil, next != language else {
            return
        }
        language = next
        UserDefaults.standard.set(next.rawValue, forKey: Self.languageKey)
        listener.setLocale(next.locale)
        refreshMode()
        status = mode == .voice ? .listening(next) : .ready
        // The starter script follows the language; your own script never changes.
        if UIText.isStarterScript(script.text) {
            useScript(Script(UIText.starterScript(next)))
        }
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
        useScript(Script(text))
        // A starter script is not saved, so it keeps following the language.
        if UIText.isStarterScript(text) {
            UserDefaults.standard.removeObject(forKey: Self.scriptKey)
        } else {
            UserDefaults.standard.set(text, forKey: Self.scriptKey)
        }
    }

    private func useScript(_ next: Script) {
        script = next
        follower = ScriptFollower(script: next)
        cursor = 0
        listener.setHints(Self.hints(for: next))
    }

    func canSend(_ command: SessionCommand) -> Bool {
        guard phase.apply(command) != phase else {
            return false
        }
        return command != .start || (script.canStart && cameraReady && busy == nil)
    }

    /// The bin: stops the take and deletes its movie and sidecar, back to how it was before Start.
    func discardTake() {
        guard phase != .idle else {
            return
        }
        let restore = startCursor
        send(.stop, discard: true)
        cursor = restore
        status = .deletingTake
    }

    func send(_ command: SessionCommand, discard: Bool = false) {
        let next = phase.apply(command)
        guard next != phase else {
            return
        }
        if command == .start {
            guard script.canStart else {
                status = .writeScriptFirst
                return
            }
            guard cameraReady, busy == nil else {
                return
            }
            // Chinese is about 260 characters a minute; English about 140 words.
            pace = PaceScroller(wordsPerMinute: script.isMostlyCJK ? 260 : 140)
            startCursor = cursor
            lastDeleted = nil
            follower = ScriptFollower(script: script, cursor: cursor)
            refreshRoute(reason: "start")
        }
        clock(next)
        phase = next
        lastTick = nil
        holding = false
        status = .phase(next)
        UIApplication.shared.isIdleTimerDisabled = next != .idle
        capture.follow(next, angle: rotation.captureAngle, script: script, position: cursor, discard: discard)
        listen(next)
        if next == .idle {
            cursor = 0
            busy = discard ? .deleting : .saving
            lastSaved = nil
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
        clock(.idle)
        phase = .idle
        cursor = 0
        holding = false
        busy = .saving
        lastSaved = nil
        listen(.idle)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    /// Starts, freezes, or clears the duration shown while recording.
    private func clock(_ next: SessionPhase) {
        let now = ProcessInfo.processInfo.systemUptime
        if phase == .idle, next == .recording {
            banked = 0
            elapsedSeconds = 0
        }
        if let rollStart, next != .recording {
            banked += now - rollStart
            self.rollStart = nil
        } else if next == .recording, rollStart == nil {
            rollStart = now
        }
        if next == .idle {
            rollStart = nil
        } else {
            updateElapsed(at: now)
        }
    }

    private func updateElapsed(at now: TimeInterval) {
        let seconds = Int(banked + (rollStart.map { now - $0 } ?? 0))
        if seconds != elapsedSeconds {
            elapsedSeconds = seconds
        }
    }

    func dismissSaved() {
        lastSaved = nil
    }

    func dismissDeleted() {
        lastDeleted = nil
    }

    /// Opens the Files app at today's date folder, or at the app's folder of all dates
    /// when nothing was recorded today.
    func openTodayFolder() {
        guard
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            return
        }
        let today = TakeFiles.dayFolder(in: documents, for: Date())
        var isFolder: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: today.path, isDirectory: &isFolder) && isFolder.boolValue
        openInFiles(exists ? today : documents)
    }

    func openInFiles(_ folder: URL) {
        let link = folder.absoluteString.replacingOccurrences(of: "file://", with: "shareddocuments://")
        guard let url = URL(string: link) else {
            return
        }
        UIApplication.shared.open(url) { [weak self] opened in
            guard !opened else {
                return
            }
            MainActor.assumeIsolated {
                self?.status = .openFilesManually
            }
        }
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
        updateElapsed(at: now)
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
