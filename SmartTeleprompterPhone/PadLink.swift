import MultipeerConnectivity
import TeleprompterCore
import UIKit

// MCPeerID is an immutable device name. The box lets the delegate hop to the main actor.
struct PeerBox: @unchecked Sendable {
    let peer: MCPeerID
}

@MainActor
final class PadLink: NSObject {
    var onStatus: (String) -> Void = { _ in }
    var cameraReady = false
    var cameraProblem = "This iPhone is not ready to record."

    private let capture: CaptureSession
    private let localPeer = MCPeerID(displayName: UIDevice.current.name)
    private var session: MCSession!
    private var advertiser: MCNearbyServiceAdvertiser!
    private var pad: MCPeerID?
    private var frozenForReconnect: MediaTime?

    init(capture: CaptureSession) {
        self.capture = capture
    }

    func start() {
        session = MCSession(peer: localPeer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        advertiser = MCNearbyServiceAdvertiser(
            peer: localPeer,
            discoveryInfo: nil,
            serviceType: "smartprompt"
        )
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
    }

    private func send(_ message: WireMessage) {
        guard let pad, session.connectedPeers.contains(pad) else {
            return
        }
        try? session.send(message.jsonUTF8(), toPeers: [pad], with: .reliable)
    }

    private func announce() {
        if cameraReady {
            onStatus(pad == nil ? "Waiting for iPad" : "Ready")
            send(.ready)
            if let frozenForReconnect {
                send(.media(frozenForReconnect))
            }
        } else {
            onStatus(cameraProblem)
            send(.failed(cameraProblem))
        }
    }

    private func handle(_ message: WireMessage) {
        Task {
            switch message {
            case .record(let id):
                await self.record(id)
            case .pause:
                await self.pause()
            case .resume:
                await self.resume()
            case .stop:
                await self.stop()
            case .writeSidecar(let id, let bytes):
                self.write(id, bytes)
            default:
                break
            }
        }
    }

    private func record(_ id: TakeID) async {
        guard cameraReady else {
            send(.failed(cameraProblem))
            return
        }
        do {
            let url = TakeStore.fileURL(relative: TakeLayout.mediaRelativePath(id))
            let time = try await capture.start(to: url)
            frozenForReconnect = nil
            onStatus("Recording")
            send(.media(time))
        } catch {
            let text = Self.describe(error)
            onStatus(text)
            send(.failed(text))
        }
    }

    private func pause() async {
        do {
            let time = try await capture.pause()
            frozenForReconnect = time
            onStatus("Paused")
            send(.media(time))
        } catch {
            let text = Self.describe(error)
            onStatus(text)
            send(.failed(text))
        }
    }

    private func resume() async {
        do {
            let time = try await capture.resume()
            onStatus("Recording")
            send(.media(time))
        } catch {
            let text = Self.describe(error)
            onStatus(text)
            send(.failed(text))
        }
    }

    private func stop() async {
        do {
            let time = try await capture.stop()
            frozenForReconnect = nil
            onStatus("Ready")
            send(.media(time))
        } catch {
            let text = Self.describe(error)
            onStatus(text)
            send(.failed(text))
        }
    }

    private func write(_ id: TakeID, _ bytes: Data) {
        do {
            try TakeStore.writeSidecar(bytes, takeID: id)
            send(.sidecarWritten(id))
        } catch {
            send(.failed("The sidecar could not be saved next to the video."))
        }
    }

    fileprivate func peerDropped() {
        pad = nil
        Task {
            if let time = await self.capture.pauseIfOpen() {
                self.frozenForReconnect = time
                self.onStatus("Paused")
            } else if self.cameraReady {
                self.onStatus("Waiting for iPad")
            }
        }
    }

    fileprivate func peerConnected(_ peer: MCPeerID) {
        pad = peer
        announce()
    }

    fileprivate func receive(_ data: Data) {
        guard let message = try? WireMessage(jsonUTF8: data) else {
            return
        }
        handle(message)
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case CaptureError.permissionDenied:
            return "Camera and microphone access is off."
        case CaptureError.missingCamera:
            return "This iPhone has no front camera."
        default:
            return "The iPhone could not record."
        }
    }
}

extension PadLink: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let box = PeerBox(peer: peerID)
        Task { @MainActor in
            if self.pad != nil {
                invitationHandler(false, nil)
                return
            }
            invitationHandler(true, self.session)
            self.peerConnected(box.peer)
        }
    }
}

extension PadLink: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let box = PeerBox(peer: peerID)
        Task { @MainActor in
            switch state {
            case .connected:
                self.peerConnected(box.peer)
            case .notConnected:
                if self.pad == box.peer {
                    self.peerDropped()
                }
            default:
                break
            }
        }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        Task { @MainActor in
            self.receive(data)
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    nonisolated func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}
}
