#if canImport(MultipeerConnectivity)
import MultipeerConnectivity

public final class PeerLink: NSObject {
    private let session: MCSession
    private let advertiser: MCNearbyServiceAdvertiser
    private let browser: MCNearbyServiceBrowser
    private let handlerLock = NSLock()
    private var commandHandler: (@Sendable (SessionCommand) -> Void)?
    private var peerHandler: (@Sendable (String?) -> Void)?

    public init(displayName: String) {
        var name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf8.count > 63 {
            name.removeLast()
        }
        if name.isEmpty {
            name = "Smart Teleprompter"
        }
        let peer = MCPeerID(displayName: name)
        session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        advertiser = MCNearbyServiceAdvertiser(
            peer: peer,
            discoveryInfo: nil,
            serviceType: SmartPrompt.serviceType
        )
        browser = MCNearbyServiceBrowser(peer: peer, serviceType: SmartPrompt.serviceType)
        super.init()
        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self
    }

    public func start() {
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
    }

    public func onCommand(_ handler: @escaping @Sendable (SessionCommand) -> Void) {
        handlerLock.lock()
        commandHandler = handler
        handlerLock.unlock()
    }

    public func onPeerName(_ handler: @escaping @Sendable (String?) -> Void) {
        handlerLock.lock()
        peerHandler = handler
        handlerLock.unlock()
    }

    public func send(_ command: SessionCommand) -> Bool {
        let peers = session.connectedPeers
        guard PeerDelivery.allowed(peerCount: peers.count) else {
            return false
        }
        do {
            try session.send(Wire.encode(command), toPeers: peers, with: .reliable)
            return true
        } catch {
            return false
        }
    }

    private func emit(_ command: SessionCommand) {
        handlerLock.lock()
        let handler = commandHandler
        handlerLock.unlock()
        handler?(command)
    }

    private func emitPeer(_ name: String?) {
        handlerLock.lock()
        let handler = peerHandler
        handlerLock.unlock()
        handler?(name)
    }
}

extension PeerLink: MCNearbyServiceAdvertiserDelegate {
    public func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        guard session.connectedPeers.isEmpty else {
            invitationHandler(false, nil)
            return
        }
        invitationHandler(true, session)
    }
}

extension PeerLink: MCNearbyServiceBrowserDelegate {
    public func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        guard session.connectedPeers.isEmpty else {
            return
        }
        browser.invitePeer(peerID, to: session, withContext: nil, timeout: 20)
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

extension PeerLink: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        switch state {
        case .connected:
            emitPeer(session.connectedPeers.first?.displayName ?? peerID.displayName)
        case .notConnected:
            emitPeer(session.connectedPeers.first?.displayName)
        default:
            break
        }
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let command = Wire.decode(data) else {
            return
        }
        emit(command)
    }

    public func session(
        _ session: MCSession,
        didReceive stream: InputStream,
        withName streamName: String,
        fromPeer peerID: MCPeerID
    ) {}

    public func session(
        _ session: MCSession,
        didStartReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        with progress: Progress
    ) {}

    public func session(
        _ session: MCSession,
        didFinishReceivingResourceWithName resourceName: String,
        fromPeer peerID: MCPeerID,
        at localURL: URL?,
        withError error: Error?
    ) {}
}
#endif
