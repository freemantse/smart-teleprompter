import MultipeerConnectivity
import TeleprompterCore
import UIKit

// MCPeerID is an immutable device name. The box lets the delegate hop to the main actor.
struct PeerBox: @unchecked Sendable {
    let peer: MCPeerID
}

enum LinkError: Error {
    case notConnected
    case timedOut
    case unexpectedReply
    case remote(String)
}

@MainActor
final class PhoneLink: NSObject {
    private(set) var peerName: String?
    private(set) var isReady = false
    var onChange: () -> Void = {}
    var onDisconnect: () -> Void = {}
    var onUnsolicitedMedia: (MediaTime) -> Void = { _ in }
    var onFailed: (String) -> Void = { _ in }

    private let localPeer = MCPeerID(displayName: UIDevice.current.name)
    private var session: MCSession!
    private var browser: MCNearbyServiceBrowser!
    private var phone: MCPeerID?
    private var waiter: CheckedContinuation<WireMessage, Error>?
    private var waiterID = 0

    func start() {
        session = MCSession(peer: localPeer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        browser = MCNearbyServiceBrowser(peer: localPeer, serviceType: "smartprompt")
        browser.delegate = self
        browser.startBrowsingForPeers()
    }

    func record(_ id: TakeID) async throws -> MediaTime {
        try await mediaReply(.record(id))
    }

    func pause() async throws -> MediaTime {
        try await mediaReply(.pause)
    }

    func resume() async throws -> MediaTime {
        try await mediaReply(.resume)
    }

    func stop() async throws -> MediaTime {
        try await mediaReply(.stop)
    }

    func writeSidecar(takeID: TakeID, bytes: Data) async throws {
        let reply = try await request(.writeSidecar(takeID: takeID, bytes: bytes))
        guard case .sidecarWritten(let written) = reply, written == takeID else {
            throw LinkError.unexpectedReply
        }
    }

    private func mediaReply(_ message: WireMessage) async throws -> MediaTime {
        let reply = try await request(message)
        guard case .media(let time) = reply else {
            throw LinkError.unexpectedReply
        }
        return time
    }

    private func request(_ message: WireMessage) async throws -> WireMessage {
        guard let phone, session.connectedPeers.contains(phone) else {
            throw LinkError.notConnected
        }
        try session.send(message.jsonUTF8(), toPeers: [phone], with: .reliable)
        let id = waiterID + 1
        waiterID = id
        return try await withCheckedThrowingContinuation { cont in
            self.waiter = cont
            Task {
                try? await Task.sleep(for: .seconds(8))
                self.expire(id)
            }
        }
    }

    private func expire(_ id: Int) {
        guard id == waiterID else {
            return
        }
        finish(.failure(LinkError.timedOut))
    }

    private func finish(_ result: Result<WireMessage, Error>) {
        guard let waiter else {
            return
        }
        self.waiter = nil
        waiter.resume(with: result)
    }

    fileprivate func found(_ peer: MCPeerID) {
        guard phone == nil else {
            return
        }
        phone = peer
        peerName = peer.displayName
        browser.invitePeer(peer, to: session, withContext: nil, timeout: 20)
        onChange()
    }

    fileprivate func lost(_ peer: MCPeerID) {
        guard phone == peer else {
            return
        }
        dropLink()
    }

    fileprivate func stateChanged(_ state: MCSessionState, peer: MCPeerID) {
        switch state {
        case .notConnected:
            if phone == peer {
                dropLink()
            }
        default:
            break
        }
    }

    fileprivate func receive(_ data: Data) {
        guard let message = try? WireMessage(jsonUTF8: data) else {
            return
        }
        switch message {
        case .ready:
            isReady = true
            onChange()
        case .media(let time):
            if waiter != nil {
                finish(.success(message))
            } else {
                onUnsolicitedMedia(time)
            }
        case .failed(let text):
            if waiter != nil {
                finish(.failure(LinkError.remote(text)))
            } else {
                onFailed(text)
            }
        case .sidecarWritten:
            finish(.success(message))
        default:
            break
        }
    }

    private func dropLink() {
        isReady = false
        phone = nil
        peerName = nil
        finish(.failure(LinkError.notConnected))
        onDisconnect()
    }
}

extension PhoneLink: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        let box = PeerBox(peer: peerID)
        Task { @MainActor in
            self.found(box.peer)
        }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        let box = PeerBox(peer: peerID)
        Task { @MainActor in
            self.lost(box.peer)
        }
    }
}

extension PhoneLink: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        let box = PeerBox(peer: peerID)
        Task { @MainActor in
            self.stateChanged(state, peer: box.peer)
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
