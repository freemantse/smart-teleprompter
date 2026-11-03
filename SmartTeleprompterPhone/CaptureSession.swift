import AVFoundation
import TeleprompterCore

enum CaptureError: Error {
    case permissionDenied
    case missingCamera
    case failedToStart
}

// Mutable fields are touched only on `queue`. The file-output delegate arrives on another queue and hops over before reading them.
final class CaptureSession: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let movie = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "app.smartteleprompter.capture")
    private var hardware: Hardware = .idle
    private var lastTime = MediaTime.zero
    private var startWait: CheckedContinuation<MediaTime, Error>?
    private var stopWait: CheckedContinuation<MediaTime, Error>?

    private enum Hardware {
        case idle
        case recording
        case paused
        case finished
    }

    func prepare() async throws {
        let video = await authorize(.video)
        let audio = await authorize(.audio)
        guard video, audio else {
            throw CaptureError.permissionDenied
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            queue.async {
                do {
                    try self.configure()
                    if !self.session.isRunning {
                        self.session.startRunning()
                    }
                    cont.resume()
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func start(to url: URL) async throws -> MediaTime {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    guard !self.movie.isRecording else {
                        cont.resume(throwing: CaptureError.failedToStart)
                        return
                    }
                    self.startWait = cont
                    self.movie.startRecording(to: url, recordingDelegate: self)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func pause() async throws -> MediaTime {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if self.hardware == .paused {
                    cont.resume(returning: self.lastTime)
                    return
                }
                guard self.movie.isRecording, !self.movie.isRecordingPaused else {
                    cont.resume(throwing: CaptureError.failedToStart)
                    return
                }
                self.movie.pauseRecording()
                self.rememberDuration()
                self.hardware = .paused
                cont.resume(returning: self.lastTime)
            }
        }
    }

    func resume() async throws -> MediaTime {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if self.hardware == .recording {
                    self.rememberDuration()
                    cont.resume(returning: self.lastTime)
                    return
                }
                guard self.hardware == .paused else {
                    cont.resume(throwing: CaptureError.failedToStart)
                    return
                }
                self.movie.resumeRecording()
                self.hardware = .recording
                cont.resume(returning: self.lastTime)
            }
        }
    }

    func stop() async throws -> MediaTime {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                if self.hardware == .finished {
                    cont.resume(returning: self.lastTime)
                    return
                }
                guard self.movie.isRecording else {
                    cont.resume(throwing: CaptureError.failedToStart)
                    return
                }
                self.stopWait = cont
                self.movie.stopRecording()
            }
        }
    }

    func pauseIfOpen() async -> MediaTime? {
        await withCheckedContinuation { cont in
            queue.async {
                switch self.hardware {
                case .paused:
                    cont.resume(returning: self.lastTime)
                case .recording:
                    self.movie.pauseRecording()
                    self.rememberDuration()
                    self.hardware = .paused
                    cont.resume(returning: self.lastTime)
                case .idle, .finished:
                    cont.resume(returning: nil)
                }
            }
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didStartRecordingTo fileURL: URL,
        from connections: [AVCaptureConnection]
    ) {
        queue.async {
            self.hardware = .recording
            self.lastTime = .zero
            self.startWait?.resume(returning: .zero)
            self.startWait = nil
        }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        queue.async {
            self.rememberDuration(from: output)
            let finishedOK = self.finishedSuccessfully(error)
            if let startWait = self.startWait {
                self.startWait = nil
                startWait.resume(throwing: error ?? CaptureError.failedToStart)
                return
            }
            self.hardware = .finished
            if finishedOK {
                self.stopWait?.resume(returning: self.lastTime)
            } else {
                self.stopWait?.resume(throwing: error ?? CaptureError.failedToStart)
            }
            self.stopWait = nil
        }
    }

    private func configure() throws {
        session.beginConfiguration()
        session.sessionPreset = .high
        defer { session.commitConfiguration() }
        guard
            let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
            let mic = AVCaptureDevice.default(for: .audio),
            let videoInput = try? AVCaptureDeviceInput(device: camera),
            let audioInput = try? AVCaptureDeviceInput(device: mic),
            session.canAddInput(videoInput),
            session.canAddInput(audioInput),
            session.canAddOutput(movie)
        else {
            throw CaptureError.missingCamera
        }
        session.addInput(videoInput)
        session.addInput(audioInput)
        session.addOutput(movie)
        if let connection = movie.connection(with: .video) {
            if connection.isVideoMirroringSupported {
                connection.isVideoMirrored = true
            }
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }

    private func authorize(_ media: AVMediaType) async -> Bool {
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

    private func rememberDuration(from output: AVCaptureFileOutput? = nil) {
        let seconds = (output ?? movie).recordedDuration.seconds
        if let time = try? MediaTime(seconds: seconds) {
            lastTime = time
        }
    }

    private func finishedSuccessfully(_ error: Error?) -> Bool {
        guard let error else {
            return true
        }
        let info = (error as NSError).userInfo
        return (info[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
    }
}
