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
    private weak var preview: AVCaptureVideoPreviewLayer?

    /// The rotation that makes a new recording come out level. Portrait is 90.
    var captureAngle: CGFloat {
        coordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
    }

    func track(_ camera: AVCaptureDevice, preview: AVCaptureVideoPreviewLayer) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: camera, previewLayer: preview)
        self.coordinator = coordinator
        self.preview = preview
        apply(coordinator.videoRotationAngleForHorizonLevelPreview)
        // The closure captures only `self` (main-actor, so Sendable) and a plain angle,
        // never the non-Sendable preview layer.
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor in
                self?.apply(angle)
            }
        }
    }

    private func apply(_ angle: CGFloat) {
        guard let connection = preview?.connection, connection.isVideoRotationAngleSupported(angle) else {
            return
        }
        connection.videoRotationAngle = angle
    }
}
