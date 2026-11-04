import AVFoundation
import SwiftUI
import UIKit

/// Shows a preview layer the model owns, sized to the view.
struct CameraPreview: UIViewRepresentable {
    let layer: AVCaptureVideoPreviewLayer

    func makeUIView(context: Context) -> PreviewHost {
        let view = PreviewHost()
        view.backgroundColor = .black
        view.host(layer)
        return view
    }

    func updateUIView(_ uiView: PreviewHost, context: Context) {
        uiView.host(layer)
    }
}

final class PreviewHost: UIView {
    private weak var hosted: AVCaptureVideoPreviewLayer?

    func host(_ preview: AVCaptureVideoPreviewLayer) {
        guard hosted !== preview else {
            return
        }
        hosted?.removeFromSuperlayer()
        preview.videoGravity = .resizeAspectFill
        layer.addSublayer(preview)
        hosted = preview
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hosted?.frame = bounds
        CATransaction.commit()
    }
}

/// Keeps the preview level as the device turns, and reports the angle a new movie should use.
@MainActor
final class Rotation {
    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?

    /// The rotation that makes a new recording come out level. Portrait is 90.
    var captureAngle: CGFloat {
        coordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
    }

    func track(_ camera: AVCaptureDevice, preview: AVCaptureVideoPreviewLayer) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
        self.coordinator = coordinator
        Self.apply(coordinator.videoRotationAngleForHorizonLevelPreview, to: preview)
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak preview] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                if let preview {
                    Self.apply(angle, to: preview)
                }
            }
        }
    }

    nonisolated private static func apply(_ angle: CGFloat, to preview: AVCaptureVideoPreviewLayer) {
        guard let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) else {
            return
        }
        connection.videoRotationAngle = angle
    }
}
