import AVFoundation
import TeleprompterCore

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
    private var active: String?
    private var input: AudioInput?
    private var script = Script("")
    private var position = 0
    private var takes: [String: (folder: URL, script: Script, log: TakeLog)] = [:]
    private var onStatus: (@Sendable (String) -> Void)?
    private var onEnded: (@Sendable () -> Void)?

    init(listener: Listener) {
        self.listener = listener
        super.init()
    }

    /// `status` gets each line for the status bar. `ended` fires when a take stops
    /// without the user tapping Stop, so the app can return to idle.
    func bind(status: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) {
        queue.async {
            self.onStatus = status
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
    func follow(_ phase: SessionPhase, angle: CGFloat, script: Script, position: Int) {
        queue.async {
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
        if let connection = movie.connection(with: .video), connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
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
        let folder = TakeFiles.folder(in: documents)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            giveUp("This device could not create the Takes folder.")
            return
        }
        if let connection = movie.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let id = UUID().uuidString
        var log = TakeLog()
        log.record(.start, mediaSec: 0, position: position, line: script.line(at: position))
        if let input {
            log.route(input, mediaSec: 0)
            AudioRouting.log.notice("Take \(id, privacy: .public) records from \(input.label, privacy: .public) [\(input.port, privacy: .public)]")
        }
        takes[id] = (folder, script, log)
        active = id
        opening = true
        movie.startRecording(to: folder.appendingPathComponent(TakeFiles.movieName(id)), recordingDelegate: self)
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

    /// Writes `Takes/<id>.json` for a finished movie and returns what was saved.
    private func saveSidecar(id: String, finalSec: Double) -> String {
        guard var take = takes.removeValue(forKey: id) else {
            return "Saved Takes/\(TakeFiles.movieName(id)). The take log was lost."
        }
        take.log.record(.stop, mediaSec: finalSec, position: position, line: take.script.line(at: position))
        do {
            try TakeFiles.write(
                TakeSidecar(id: id, script: take.script, events: take.log.events, audioInputs: take.log.audioInputs),
                in: take.folder
            )
            let mic = take.log.audioInputs.first.map { " Mic: \($0.input.label)." } ?? ""
            return "Saved Takes/\(TakeFiles.movieName(id)) and Takes/\(TakeFiles.sidecarName(id)).\(mic)"
        } catch {
            return "Saved Takes/\(TakeFiles.movieName(id)). The sidecar could not be written."
        }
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
        let id = outputFileURL.deletingPathExtension().lastPathComponent
        let finalSec = output.recordedDuration.seconds
        queue.async {
            self.opening = false
            if self.active == id {
                self.active = nil
            }
            let ok = Self.finished(error)
            let saved = ok ? self.saveSidecar(id: id, finalSec: finalSec) : nil
            if !ok {
                self.takes[id] = nil
            }
            if let saved, self.desired == .idle {
                self.report(saved)
                return
            }
            self.giveUp(saved.map { "The recording stopped. \($0)" } ?? "The recording failed.")
        }
    }

    private static func finished(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
