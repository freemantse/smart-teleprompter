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
    private var takes: [String: (id: String, folder: URL, startedAt: Date, script: Script, log: TakeLog)] = [:]
    /// Takes the user threw away with the bin. Their movie is deleted when it finishes,
    /// and no sidecar is written.
    private var discarded: Set<String> = []
    private var onStatus: (@Sendable (String) -> Void)?
    private var onSaved: (@Sendable (SavedTake) -> Void)?
    private var onEnded: (@Sendable () -> Void)?

    init(listener: Listener) {
        self.listener = listener
        super.init()
    }

    /// `status` gets each line for the status bar. `saved` fires once per take written to disk.
    /// `ended` fires when a take stops without the user tapping Stop, so the app can return to idle.
    func bind(
        status: @escaping @Sendable (String) -> Void,
        saved: @escaping @Sendable (SavedTake) -> Void,
        ended: @escaping @Sendable () -> Void
    ) {
        queue.async {
            self.onStatus = status
            self.onSaved = saved
            self.onEnded = ended
        }
    }

    /// Asks for the camera and the microphone, builds the session, and starts it.
    /// Returns the front camera when the session is ready, or why it is not,
    /// and whether speech recognition can hear the session's microphone.
    func prepare() async -> (camera: AVCaptureDevice?, problem: String?, hearsSpeech: Bool) {
        let video = await Self.access(.video)
        let audio = await Self.access(.audio)
        return await withCheckedContinuation { cont in
            queue.async {
                guard video && audio else {
                    cont.resume(returning: (nil, "Camera and microphone access is off. Turn both on in Settings.", false))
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

    private func configure() -> (camera: AVCaptureDevice?, problem: String?) {
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
        else {
            return (nil, "This device has no front camera. The simulator often has none.")
        }
        if configured {
            return (camera, nil)
        }
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            return (nil, "This device has no microphone.")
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
                return (nil, "The camera could not be added to the session.")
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
            return (nil, error.localizedDescription)
        }
        if let connection = movie.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            // H.264 in a .mov opens in every editor and in ffmpeg. HEVC is smaller but less portable.
            if movie.availableVideoCodecTypes.contains(.h264) {
                movie.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: connection)
            }
        }
        configured = true
        return (camera, nil)
    }

    private func reconcile() {
        switch desired {
        case .idle:
            if movie.isRecording || movie.isRecordingPaused {
                mark(.stop)
                active = nil
                movie.stopRecording()
            }
        case .paused:
            if movie.isRecording, !movie.isRecordingPaused {
                mark(.pause)
                movie.pauseRecording()
            }
        case .recording:
            if movie.isRecordingPaused {
                mark(.resume)
                movie.resumeRecording()
            } else if !movie.isRecording, !opening {
                start()
            }
        }
    }

    private func start() {
        guard configured else {
            giveUp("The camera is not ready.")
            return
        }
        guard
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            giveUp("This device could not find its Documents folder.")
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
            giveUp("This device could not create the \(folder.lastPathComponent) folder.")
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
        takes[Self.key(url)] = (id, folder, startedAt, script, log)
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
            folder: take.folder.lastPathComponent,
            recordedAt: TakeFiles.timestamp(take.startedAt)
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

    private static func describe(_ saved: SavedTake) -> String {
        let mic = saved.mic.map { " Mic: \($0)." } ?? ""
        let log = saved.sidecarSaved ? "" : " The take log could not be written."
        return "Saved \(saved.take) in \(saved.folderName).\(mic)\(log)"
    }

    private func giveUp(_ reason: String) {
        report(reason)
        desired = .idle
        onEnded?()
    }

    private func report(_ text: String) {
        onStatus?(text)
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
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        queue.async {
            self.opening = false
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
            if self.discarded.remove(key) != nil {
                self.takes[key] = nil
                self.delete(outputFileURL)
                return
            }
            let ok = Self.finished(error)
            let saved = ok ? self.saveSidecar(at: outputFileURL, finalSec: finalSec) : nil
            if !ok {
                self.takes[key] = nil
            }
            if let saved {
                self.onSaved?(saved)
            }
            if let saved, self.desired == .idle {
                self.report(Self.describe(saved))
                return
            }
            self.giveUp(saved.map { "The recording stopped. \(Self.describe($0))" } ?? "The recording failed.")
        }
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
        report(failed ? "\(name) could not be fully deleted. Remove it in Files." : "Take deleted.")
    }

    private static func finished(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
