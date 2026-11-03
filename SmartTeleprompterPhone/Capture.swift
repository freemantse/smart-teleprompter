import AVFoundation
import TeleprompterCore

final class Capture: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "app.smartteleprompter.capture")
    private var ready = false
    private var reason = "Starting the camera."
    private var desired = SessionPhase.idle
    private var opening = false
    private var active: String?
    private var takes: [String: (folder: URL, log: TakeLog)] = [:]
    private var onStatus: (@Sendable (String) -> Void)?
    private var onFailed: (@Sendable () -> Void)?

    var canRecord: Bool {
        queue.sync { ready }
    }

    var blockedReason: String {
        queue.sync { reason }
    }

    func bind(
        status: @escaping @Sendable (String) -> Void,
        failed: @escaping @Sendable () -> Void
    ) {
        queue.async {
            self.onStatus = status
            self.onFailed = failed
        }
    }

    func prepare() async {
        let video = await Self.access(.video)
        let audio = await Self.access(.audio)
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            self.queue.async {
                if video && audio {
                    self.configure()
                } else {
                    self.ready = false
                    self.reason = "Camera and microphone access is off."
                }
                if self.ready, !self.session.isRunning {
                    self.session.startRunning()
                }
                self.report(self.ready ? "Ready" : self.reason)
                cont.resume()
            }
        }
    }

    func follow(_ phase: SessionPhase) {
        queue.async {
            self.desired = phase
            self.reconcile()
        }
    }

    private func configure() {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            ready = false
            reason = "This iPhone has no front camera. The simulator often has none."
            return
        }
        guard let mic = AVCaptureDevice.default(for: .audio) else {
            ready = false
            reason = "This iPhone has no microphone."
            return
        }
        let video: AVCaptureDeviceInput
        let audio: AVCaptureDeviceInput
        do {
            video = try AVCaptureDeviceInput(device: camera)
            audio = try AVCaptureDeviceInput(device: mic)
        } catch {
            ready = false
            reason = error.localizedDescription
            return
        }
        guard session.canAddInput(video), session.canAddInput(audio), session.canAddOutput(movie) else {
            ready = false
            reason = "The camera could not be added to the session."
            return
        }
        session.addInput(video)
        session.addInput(audio)
        session.addOutput(movie)
        if let connection = movie.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        ready = true
        reason = "Ready"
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
                report("Paused")
            }
        case .recording:
            if movie.isRecordingPaused {
                mark(.resume)
                movie.resumeRecording()
                report("Recording")
            } else if movie.isRecording {
                report("Recording")
            } else if !opening {
                start()
            }
        }
    }

    private func start() {
        guard ready else {
            report(reason)
            desired = .idle
            onFailed?()
            return
        }
        guard
            let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else {
            giveUp()
            return
        }
        let folder = TakeFiles.folder(in: documents)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            giveUp()
            return
        }
        let id = UUID().uuidString
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        takes[id] = (folder, log)
        active = id
        opening = true
        movie.startRecording(to: folder.appendingPathComponent(TakeFiles.movieName(id)), recordingDelegate: self)
    }

    private func mark(_ command: SessionCommand) {
        guard let active else {
            return
        }
        takes[active]?.log.record(command, mediaSec: movie.recordedDuration.seconds)
    }

    /// Writes `Takes/<id>.json` for a finished movie and returns what was saved.
    private func saveSidecar(id: String, finalSec: Double) -> String {
        guard var take = takes.removeValue(forKey: id) else {
            return "Saved Takes/\(TakeFiles.movieName(id)). The iPhone lost the take log."
        }
        take.log.record(.stop, mediaSec: finalSec)
        do {
            try TakeFiles.write(TakeSidecar(id: id, events: take.log.events), in: take.folder)
            return "Saved Takes/\(TakeFiles.movieName(id)) and Takes/\(TakeFiles.sidecarName(id))"
        } catch {
            return "Saved Takes/\(TakeFiles.movieName(id)). The iPhone could not write the sidecar."
        }
    }

    private func giveUp() {
        report("The iPhone could not record.")
        desired = .idle
        onFailed?()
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
            let ok = self.finished(error)
            let saved = ok ? self.saveSidecar(id: id, finalSec: finalSec) : nil
            if !ok {
                self.takes[id] = nil
            }
            if let saved, self.desired == .idle {
                self.report(saved)
                return
            }
            self.desired = .idle
            self.report(saved.map { "The recording stopped. \($0)" } ?? "The iPhone could not record.")
            self.onFailed?()
        }
    }

    private func finished(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
