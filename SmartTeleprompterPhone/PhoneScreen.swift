import AVFoundation
import SwiftUI

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        uiView.previewLayer.session = session
        if let connection = uiView.previewLayer.connection, connection.isVideoMirroringSupported {
            connection.isVideoMirrored = true
        }
    }
}

final class PreviewView: UIView {
    override class var layerClass: AnyClass {
        AVCaptureVideoPreviewLayer.self
    }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}

@MainActor
@Observable
final class PhoneController {
    var status = "Waiting for iPad"
    var showPreview = false
    let capture = CaptureSession()
    private var link: PadLink?

    func start() async {
        guard link == nil else {
            return
        }
        let link = PadLink(capture: capture)
        link.onStatus = { [weak self] text in
            self?.status = text
        }
        do {
            try await capture.prepare()
            link.cameraReady = true
            showPreview = true
            status = "Waiting for iPad"
        } catch {
            link.cameraReady = false
            showPreview = false
            switch error {
            case CaptureError.permissionDenied:
                link.cameraProblem = "Camera and microphone access is off."
            case CaptureError.missingCamera:
                link.cameraProblem = "This iPhone has no front camera. The simulator often has none."
            default:
                link.cameraProblem = "The iPhone could not record."
            }
            status = link.cameraProblem
        }
        link.start()
        self.link = link
    }
}

struct PhoneScreen: View {
    @State private var controller = PhoneController()

    var body: some View {
        ZStack(alignment: .top) {
            if controller.showPreview {
                CameraPreview(session: controller.capture.session)
                    .ignoresSafeArea()
            } else {
                Color.black.ignoresSafeArea()
            }
            Text(controller.status)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(.top, 24)
        }
        .task {
            await controller.start()
        }
    }
}

@main
struct PhoneApp: App {
    var body: some Scene {
        WindowGroup {
            PhoneScreen()
        }
    }
}
