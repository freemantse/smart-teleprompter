import AVFoundation
import SwiftUI
import TeleprompterCore
import UIKit

struct PhoneScreen: View {
    @StateObject private var model = PhoneModel()

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CameraPreview(session: model.capture.session)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.peerName.map { "Connected to \($0)" } ?? "Not connected")
                        .font(.headline)
                    Text(model.status)
                    Text(model.phase.label)
                        .font(.subheadline)
                }
                .padding(12)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
                Spacer()
                TransportBar(phase: model.phase, connected: model.peerName != nil, send: model.send)
                    .padding(12)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
            }
            .padding(16)
            .foregroundStyle(.white)
        }
        .preferredColorScheme(.dark)
        .task {
            await model.prepare()
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewHost {
        let view = PreviewHost()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: PreviewHost, context: Context) {}
}

private final class PreviewHost: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }
}

@MainActor
final class PhoneModel: ObservableObject {
    @Published private(set) var phase = SessionPhase.idle
    @Published private(set) var peerName: String?
    @Published private(set) var status = "Starting the camera."
    let capture = Capture()
    private let link: PeerLink

    init() {
        let link = PeerLink(displayName: UIDevice.current.name)
        self.link = link
        capture.bind(
            status: { @Sendable [weak self] text in
                Task { @MainActor in
                    self?.status = text
                }
            },
            failed: { @Sendable [weak self] in
                Task { @MainActor in
                    self?.failTake()
                }
            }
        )
        link.onCommand { @Sendable [weak self] command in
            Task { @MainActor in
                self?.receive(command)
            }
        }
        link.onPeerName { @Sendable [weak self] name in
            Task { @MainActor in
                self?.peerName = name
            }
        }
        link.start()
    }

    func failTake() {
        let delivered = link.send(.stop)
        if phase != .idle {
            phase = .idle
            capture.follow(.idle)
        }
        if !delivered {
            status = "\(status) The other device did not get Stop."
        }
    }

    func prepare() async {
        await capture.prepare()
    }

    func send(_ command: SessionCommand) {
        let proposed = phase.apply(command)
        guard proposed != phase else {
            return
        }
        if phase == .idle, proposed == .recording, !capture.canRecord {
            status = capture.blockedReason
            return
        }
        guard link.send(command) else {
            status = peerName == nil ? "Not connected." : "The other device did not get \(command.title)."
            return
        }
        phase = PeerDelivery.phase(phase, applying: command, delivered: true)
        capture.follow(phase)
    }

    private func receive(_ command: SessionCommand) {
        let next = phase.apply(command)
        guard next != phase else {
            return
        }
        if phase == .idle, next == .recording, !capture.canRecord {
            status = capture.blockedReason
            if !link.send(.stop) {
                status = "\(status) The other device did not get Stop."
            }
            return
        }
        phase = next
        capture.follow(next)
    }
}
