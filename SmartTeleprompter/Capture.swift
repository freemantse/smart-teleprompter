import AVFoundation

/// Owns the capture session. Every session change runs on `queue`.
final class Capture: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.smartteleprompter.capture")
    private var configured = false

    /// Asks for the camera and the microphone, builds the session, and starts it.
    /// Returns the front camera when the session is ready, or why it is not.
    func prepare() async -> (camera: AVCaptureDevice?, problem: String?) {
        let video = await Self.access(.video)
        let audio = await Self.access(.audio)
        return await withCheckedContinuation { cont in
            queue.async {
                guard video && audio else {
                    cont.resume(returning: (nil, "Camera and microphone access is off. Turn both on in Settings."))
                    return
                }
                let result = self.configure()
                if result.camera != nil, !self.session.isRunning {
                    self.session.startRunning()
                }
                cont.resume(returning: result)
            }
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
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high
        do {
            let video = try AVCaptureDeviceInput(device: camera)
            let audio = try AVCaptureDeviceInput(device: mic)
            guard session.canAddInput(video), session.canAddInput(audio) else {
                return (nil, "The camera could not be added to the session.")
            }
            session.addInput(video)
            session.addInput(audio)
        } catch {
            return (nil, error.localizedDescription)
        }
        configured = true
        return (camera, nil)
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
}
