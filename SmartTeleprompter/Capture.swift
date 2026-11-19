import AVFoundation
import TeleprompterCore

/// A take that finished and was written to disk.
struct SavedTake: Equatable, Sendable {
    /// For example `take(3)`.
    let take: String
    /// For example `07_11_2026`.
    let folderName: String
    let folderURL: URL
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
    /// The microphone iOS routes from, for the log line at Start.
    private var input: AudioInput?
    /// Takes the user threw away with the bin. Their movie is deleted when it finishes.
    private var discarded: Set<String> = []
    private var onStatus: (@Sendable (CaptureNotice) -> Void)?
    private var onEnded: (@Sendable () -> Void)?
    private var onSettled: (@Sendable (SavedTake?) -> Void)?

    init(listener: Listener) {
        self.listener = listener
        super.init()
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
    /// With `discard`, the take stops and its movie is deleted instead of saved.
    func follow(_ phase: SessionPhase, angle: CGFloat, discard: Bool = false) {
        queue.async {
            if discard, phase == .idle, let active = self.active {
                self.discarded.insert(active)
            }
            self.desired = phase
            self.angle = angle
            self.reconcile()
        }
    }

    /// Remembers the microphone iOS routes from, for the log line at Start.
    func route(_ input: AudioInput?) {
        queue.async {
            self.input = input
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
            }
        }
        configured = true
        return (camera, nil)
    }

    private func reconcile() {
        switch desired {
        case .idle:
            if movie.isRecording || movie.isRecordingPaused {
                active = nil
                movie.stopRecording()
            }
        case .paused:
            if movie.isRecording, !movie.isRecordingPaused {
                movie.pauseRecording()
            }
        case .recording:
            if movie.isRecordingPaused {
                movie.resumeRecording()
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
        if let input {
            AudioRouting.log.notice("Take \(folder.lastPathComponent, privacy: .public)/\(id, privacy: .public) records from \(input.label, privacy: .public) [\(input.port, privacy: .public)]")
        }
        active = Self.key(url)
        opening = true
        movie.startRecording(to: url, recordingDelegate: self)
    }

    /// `07_11_2026/take(3)` for `.../07_11_2026/take(3).mov`.
    private static func key(_ movieURL: URL) -> String {
        let folder = movieURL.deletingLastPathComponent().lastPathComponent
        return "\(folder)/\(movieURL.deletingPathExtension().lastPathComponent)"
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
        queue.async {
            self.opening = false
            if self.active == key {
                self.active = nil
            }
            // Speech stops with the movie. A no-op after Stop, which already ended it.
            self.listener.end()
            if self.discarded.remove(key) != nil {
                self.delete(outputFileURL)
                return
            }
            guard Self.finished(error) else {
                // A partial movie may not play, and it would take the next take's number.
                _ = self.remove(outputFileURL)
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
            let folder = outputFileURL.deletingLastPathComponent()
            let saved = SavedTake(
                take: outputFileURL.deletingPathExtension().lastPathComponent,
                folderName: folder.lastPathComponent,
                folderURL: folder
            )
            self.report(.saved(saved, unexpected: unexpected))
            self.onSettled?(saved)
        }
    }

    /// Deletes a thrown-away take and reports it.
    private func delete(_ movieURL: URL) {
        let removed = remove(movieURL)
        let name = movieURL.deletingPathExtension().lastPathComponent
        report(removed ? .deleted : .deleteFailed(take: name))
        onSettled?(nil)
    }

    /// Removes a movie, and its date folder if that leaves it empty, so the Files app looks
    /// as it did before the take. False when the movie is still there.
    private func remove(_ movieURL: URL) -> Bool {
        let files = FileManager.default
        let folder = movieURL.deletingLastPathComponent()
        var removed = true
        if files.fileExists(atPath: movieURL.path) {
            do {
                try files.removeItem(at: movieURL)
            } catch {
                removed = false
            }
        }
        if let left = try? files.contentsOfDirectory(atPath: folder.path), left.isEmpty {
            try? files.removeItem(at: folder)
        }
        return removed
    }

    private static func finished(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
