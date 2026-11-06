import AVFoundation
import TeleprompterCore

/// A take that finished and was written to disk.
struct SavedTake: Equatable, Sendable {
    /// For example `take(3)`.
    let take: String
    /// For example `07_11_2026`.
    let folderName: String
    let folderURL: URL
    /// The microphone it started recording from, if known.
    let mic: String?
    /// False when the movie saved but its JSON log did not.
    let sidecarSaved: Bool
}

/// What happened to the camera or a take, for the status line. The screen words it
/// in the app's language.
enum CaptureNotice: Equatable, Sendable {
    case cameraAccessOff
    case noFrontCamera
    case noMicrophone
    case cameraNotAdded
    /// An error iOS described, already in the iPhone's language.
    case system(String)
    case cameraNotReady
    case noDocuments
    case folderNotCreated(String)
    case recordingFailed
    case saving(take: String)
    /// `unexpected` when the movie stopped without Stop.
    case saved(SavedTake, unexpected: Bool)
    case deleted
    case deleteFailed(take: String)
}

/// Owns the capture session and the movie file. Every session change runs on `queue`.
final class Capture: NSObject, AVCaptureFileOutputRecordingDelegate, AVCaptureAudioDataOutputSampleBufferDelegate,
    @unchecked Sendable {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let audioTap = AVCaptureAudioDataOutput()
    private let listener: Listener
    private let queue = DispatchQueue(label: "app.smartteleprompter.capture")
    private let audioQueue = DispatchQueue(label: "app.smartteleprompter.audio")
    private var configured = false
    private var tapsAudio = false
    private var desired = SessionPhase.idle
    private var angle: CGFloat = 90
    private var opening = false
    /// The movie being recorded, as `<date folder>/<take>`. Take names repeat across
    /// date folders, so takes are keyed by both.
    private var active: String?
    private var input: AudioInput?
    private var script = Script("")
    private var position = 0
    /// Everything one take collects until its sidecar is written.
    private struct TakeState {
        let id: String
        let folder: URL
        let startedAt: Date
        let script: Script
        var log: TakeLog
        let language: String
        let video: VideoInfo?
        /// One per rolling stretch: an audio sample's presentation time and the movie time it
        /// landed on. Converts recognizer times, which count from sample times, to movie time.
        var anchors: [(pts: Double, media: Double)] = []
    }

    private var takes: [String: TakeState] = [:]
    private var camera: AVCaptureDevice?
    private var codec = "hevc"
    /// Set when a rolling stretch begins; the next audio sample becomes its anchor.
    private let anchorLock = NSLock()
    private var needsAnchor = false
    /// Takes the user threw away with the bin. Their movie is deleted when it finishes,
    /// and no sidecar is written.
    private var discarded: Set<String> = []
    private var onStatus: (@Sendable (CaptureNotice) -> Void)?
    private var onEnded: (@Sendable () -> Void)?
    private var onSettled: (@Sendable (SavedTake?) -> Void)?

    init(listener: Listener) {
        self.listener = listener
        super.init()
        listener.bind(words: { [weak self] utterance, firstPTS, segments in
            guard let self else {
                return
            }
            self.queue.async {
                self.hear(utterance: utterance, firstPTS: firstPTS, segments: segments)
            }
        })
    }

    /// `status` gets each line for the status bar.
    /// `ended` fires when a take stops without the user tapping Stop, so the app can return to idle.
    /// `settled` fires exactly once per take that Start began, when nothing more will happen to it:
    /// with the saved take, or nil when it was deleted by the bin or failed. Start stays blocked until then.
    func bind(
        status: @escaping @Sendable (CaptureNotice) -> Void,
        ended: @escaping @Sendable () -> Void,
        settled: @escaping @Sendable (SavedTake?) -> Void
    ) {
        queue.async {
            self.onStatus = status
            self.onEnded = ended
            self.onSettled = settled
        }
    }

    /// Asks for the camera and the microphone, builds the session, and starts it.
    /// Returns the front camera when the session is ready, or why it is not,
    /// and whether speech recognition can hear the session's microphone.
    func prepare() async -> (camera: AVCaptureDevice?, problem: CaptureNotice?, hearsSpeech: Bool) {
        let video = await Self.access(.video)
        let audio = await Self.access(.audio)
        return await withCheckedContinuation { cont in
            queue.async {
                guard video && audio else {
                    cont.resume(returning: (nil, .cameraAccessOff, false))
                    return
                }
                let result = self.configure()
                if result.camera != nil, !self.session.isRunning {
                    self.session.startRunning()
                }
                cont.resume(returning: (result.camera, result.problem, self.tapsAudio))
            }
        }
    }

    /// Drives the movie to match the take phase. `angle` levels a new movie.
    /// `script` and `position` are what the prompt shows at this control.
    /// With `discard`, the take stops and its movie and sidecar are deleted instead of saved.
    func follow(_ phase: SessionPhase, angle: CGFloat, script: Script, position: Int, discard: Bool = false) {
        queue.async {
            if discard, phase == .idle, let active = self.active {
                self.discarded.insert(active)
            }
            self.desired = phase
            self.angle = angle
            self.script = script
            self.position = position
            self.reconcile()
        }
    }

    /// Records the microphone iOS routes from, now and on the active take's timeline.
    func route(_ input: AudioInput?) {
        queue.async {
            self.input = input
            guard let input, let active = self.active else {
                return
            }
            self.takes[active]?.log.route(input, mediaSec: self.movie.recordedDuration.seconds)
        }
    }

    /// Puts a prompt move on the active take's timeline at the movie's current duration.
    func note(_ move: FollowMove, source: MoveSource, spoken: String?) {
        queue.async {
            switch move {
            case let .advance(_, to), let .jumpBack(_, to):
                self.position = to
            case let .hold(at):
                self.position = at
            }
            guard let active = self.active, let take = self.takes[active] else {
                return
            }
            self.takes[active]?.log.note(
                move,
                source: source,
                spoken: spoken,
                line: take.script.line(at: self.position),
                mediaSec: self.movie.recordedDuration.seconds
            )
        }
    }

    private func configure() -> (camera: AVCaptureDevice?, problem: CaptureNotice?) {
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        else {
            return (nil, .noFrontCamera)
        }
        if configured {
            return (camera, nil)
        }
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            return (nil, .noMicrophone)
        }
        // The app owns the audio session so a Bluetooth or USB mic (for example a DJI
        // receiver) stays the route. The capture session records whatever that route is.
        session.automaticallyConfiguresApplicationAudioSession = false
        _ = AudioRouting.configure()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        do {
            let video = try AVCaptureDeviceInput(device: camera)
            let audio = try AVCaptureDeviceInput(device: mic)
            guard session.canAddInput(video), session.canAddInput(audio), session.canAddOutput(movie) else {
                return (nil, .cameraNotAdded)
            }
            session.addInput(video)
            session.addInput(audio)
            session.addOutput(movie)
            // Speech hears the same audio the movie records. If the session cannot carry
            // a second audio output, voice follow is off and the prompt uses a fixed pace.
            if session.canAddOutput(audioTap) {
                audioTap.setSampleBufferDelegate(self, queue: audioQueue)
                session.addOutput(audioTap)
                tapsAudio = true
            }
        } catch {
            return (nil, .system(error.localizedDescription))
        }
        if let connection = movie.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            // H.264 in a .mov opens in every editor and in ffmpeg. HEVC is smaller but less portable.
            if movie.availableVideoCodecTypes.contains(.h264) {
                movie.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: connection)
                codec = "h264"
            }
        }
        self.camera = camera
        configured = true
        return (camera, nil)
    }

    private func reconcile() {
        switch desired {
        case .idle:
            if movie.isRecording || movie.isRecordingPaused {
                anchor(false)
                mark(.stop)
                active = nil
                movie.stopRecording()
            }
        case .paused:
            if movie.isRecording, !movie.isRecordingPaused {
                anchor(false)
                mark(.pause)
                movie.pauseRecording()
            }
        case .recording:
            if movie.isRecordingPaused {
                mark(.resume)
                movie.resumeRecording()
                anchor(true)
            } else if !movie.isRecording, !opening {
                start()
            }
        }
    }

    private func start() {
        guard configured else {
            giveUp(.cameraNotReady)
            return
        }
        guard
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            giveUp(.noDocuments)
            return
        }
        // The folder is the day Start was tapped, so a take that runs past midnight stays together.
        let startedAt = Date()
        let folder = TakeFiles.dayFolder(in: documents, for: startedAt)
        let existing: [String]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            existing = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        } catch {
            giveUp(.folderNotCreated(folder.lastPathComponent))
            return
        }
        if let connection = movie.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let id = TakeFiles.takeID(TakeFiles.nextTakeNumber(existing: existing))
        let url = folder.appendingPathComponent(TakeFiles.movieName(id))
        var log = TakeLog()
        log.record(.start, mediaSec: 0, position: position, line: script.line(at: position))
        if let input {
            log.route(input, mediaSec: 0)
            AudioRouting.log.notice("Take \(folder.lastPathComponent, privacy: .public)/\(id, privacy: .public) records from \(input.label, privacy: .public) [\(input.port, privacy: .public)]")
        }
        takes[Self.key(url)] = TakeState(
            id: id,
            folder: folder,
            startedAt: startedAt,
            script: script,
            log: log,
            language: listener.localeIdentifier,
            video: videoInfo()
        )
        active = Self.key(url)
        opening = true
        movie.startRecording(to: url, recordingDelegate: self)
    }

    private func mark(_ command: SessionCommand) {
        guard let active, let take = takes[active] else {
            return
        }
        takes[active]?.log.record(
            command,
            mediaSec: movie.recordedDuration.seconds,
            position: position,
            line: take.script.line(at: position)
        )
    }

    /// Writes `<date>/take(N).json` for a finished movie and returns what was saved.
    private func saveSidecar(at movieURL: URL, finalSec: Double) -> SavedTake {
        let folder = movieURL.deletingLastPathComponent()
        let id = movieURL.deletingPathExtension().lastPathComponent
        guard var take = takes.removeValue(forKey: Self.key(movieURL)) else {
            return SavedTake(take: id, folderName: folder.lastPathComponent, folderURL: folder, mic: nil, sidecarSaved: false)
        }
        take.log.record(.stop, mediaSec: finalSec, position: position, line: take.script.line(at: position))
        let sidecar = TakeSidecar(
            id: take.id,
            script: take.script,
            events: take.log.events,
            audioInputs: take.log.audioInputs,
            words: take.log.words,
            folder: take.folder.lastPathComponent,
            recordedAt: TakeFiles.timestamp(take.startedAt),
            language: take.language,
            durationSec: finalSec,
            video: take.video
        )
        let written = (try? TakeFiles.write(sidecar, in: take.folder)) != nil
        return SavedTake(
            take: take.id,
            folderName: take.folder.lastPathComponent,
            folderURL: take.folder,
            mic: take.log.audioInputs.first?.input.label,
            sidecarSaved: written
        )
    }

    /// `07_11_2026/take(3)` for `.../07_11_2026/take(3).mov`.
    private static func key(_ movieURL: URL) -> String {
        let folder = movieURL.deletingLastPathComponent().lastPathComponent
        return "\(folder)/\(movieURL.deletingPathExtension().lastPathComponent)"
    }

    /// The movie's size, frame rate, and codec, as the camera is set up now.
    private func videoInfo() -> VideoInfo? {
        guard let camera else {
            return nil
        }
        let size = CMVideoFormatDescriptionGetDimensions(camera.activeFormat.formatDescription)
        let long = Int(max(size.width, size.height))
        let short = Int(min(size.width, size.height))
        let portrait = Int(angle) % 180 != 0
        let frame = camera.activeVideoMinFrameDuration.seconds
        return VideoInfo(
            width: portrait ? short : long,
            height: portrait ? long : short,
            fps: frame.isFinite && frame > 0 ? 1 / frame : 30,
            codec: codec,
            mirrored: true
        )
    }

    private func anchor(_ needed: Bool) {
        anchorLock.lock()
        needsAnchor = needed
        anchorLock.unlock()
    }

    /// Puts a finished utterance's words on the movie timeline of the take that heard them.
    private func hear(utterance: Int, firstPTS: Double, segments: [HeardSegment]) {
        // The take whose recording began most recently before this utterance did. The
        // recognizer starts a moment before the movie, hence the one-second allowance.
        // Failing that, the only take there is: Start waits until the last take settled, and
        // words still out by then were abandoned, so no other take can have heard them.
        let owner = takes
            .filter { $0.value.anchors.first.map { $0.pts <= firstPTS + 1 } ?? false }
            .max { $0.value.anchors[0].pts < $1.value.anchors[0].pts }?
            .key ?? (takes.count == 1 ? takes.keys.first : nil)
        guard let owner, var take = takes[owner] else {
            return
        }
        let anchor = take.anchors.last(where: { $0.pts <= firstPTS + 1 }) ?? take.anchors.first
        // Not clamped: words spoken before the movie began come out negative, and the log
        // drops or trims each one, instead of shifting the whole sentence later.
        let base = anchor.map { $0.media + (firstPTS - $0.pts) } ?? 0
        take.log.hear(segments.map {
            SpokenWord(
                text: $0.text,
                start: base + $0.offset,
                end: base + $0.offset + $0.duration,
                conf: $0.confidence,
                utterance: utterance
            )
        })
        takes[owner] = take
    }

    private func addAnchor(pts: Double, media: Double) {
        guard let active, takes[active] != nil else {
            return
        }
        takes[active]?.anchors.append((pts, media))
    }

    /// The take could not start or its movie failed: back to idle with nothing saved.
    private func giveUp(_ reason: CaptureNotice) {
        report(reason)
        desired = .idle
        onEnded?()
        onSettled?(nil)
    }

    private func report(_ notice: CaptureNotice) {
        onStatus?(notice)
    }

    private static func access(_ media: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { cont in
                AVCaptureDevice.requestAccess(for: media) { cont.resume(returning: $0) }
            }
        default:
            return false
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        listener.append(sampleBuffer)
        anchorLock.lock()
        let needed = needsAnchor
        needsAnchor = false
        anchorLock.unlock()
        if needed {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            let media = movie.recordedDuration.seconds
            queue.async {
                self.addAnchor(pts: pts, media: media.isFinite ? media : 0)
            }
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        queue.async {
            self.opening = false
            self.anchor(true)
            self.reconcile()
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        let key = Self.key(outputFileURL)
        let finalSec = output.recordedDuration.seconds
        queue.async {
            self.opening = false
            if self.active == key {
                self.active = nil
            }
            // Speech stops with the movie. A no-op after Stop, which already ended it.
            self.listener.end()
            if self.discarded.remove(key) != nil {
                self.takes[key] = nil
                self.listener.abandon()
                self.delete(outputFileURL)
                return
            }
            let ok = Self.finished(error)
            guard ok else {
                self.takes[key] = nil
                self.listener.abandon()
                self.giveUp(.recordingFailed)
                return
            }
            // A movie that ended without Stop, for example on a full disk: back to idle now,
            // and save it like any other take.
            let unexpected = self.desired != .idle
            if unexpected {
                self.desired = .idle
                self.onEnded?()
            }
            // The recognizer delivers the last sentence's words a moment after Stop.
            // Start stays blocked until `settled`, so the wait cannot overlap the next take.
            self.report(.saving(take: outputFileURL.deletingPathExtension().lastPathComponent))
            self.listener.drain(timeout: 1.5) {
                self.queue.async {
                    self.finishSave(outputFileURL, finalSec: finalSec, unexpected: unexpected)
                }
            }
        }
    }

    private func finishSave(_ movieURL: URL, finalSec: Double, unexpected: Bool) {
        let saved = saveSidecar(at: movieURL, finalSec: finalSec)
        report(.saved(saved, unexpected: unexpected))
        onSettled?(saved)
    }

    /// Removes a thrown-away take's movie and sidecar, and its date folder if that leaves it empty,
    /// so the Files app looks as it did before the take.
    private func delete(_ movieURL: URL) {
        let files = FileManager.default
        let folder = movieURL.deletingLastPathComponent()
        let sidecar = folder.appendingPathComponent(TakeFiles.sidecarName(movieURL.deletingPathExtension().lastPathComponent))
        var failed = false
        for url in [movieURL, sidecar] where files.fileExists(atPath: url.path) {
            do {
                try files.removeItem(at: url)
            } catch {
                failed = true
            }
        }
        if let left = try? files.contentsOfDirectory(atPath: folder.path), left.isEmpty {
            try? files.removeItem(at: folder)
        }
        let name = movieURL.deletingPathExtension().lastPathComponent
        report(failed ? .deleteFailed(take: name) : .deleted)
        onSettled?(nil)
    }

    private static func finished(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
