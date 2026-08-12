import Foundation
import MultipeerConnectivity
import Observation

/// MultipeerConnectivity predates Swift concurrency annotations. Delegate values are
/// immutable snapshots here and are transferred immediately to MainActor ownership.
struct MultipeerDelegateValue<Value>: @unchecked Sendable {
    let value: Value
}

@MainActor
@Observable
final class PeerSession: NSObject {
    let localPeerID: MCPeerID
    let session: MCSession
    private(set) var connectedPeers: [MCPeerID] = []
    var onData: ((Data, MCPeerID) -> Void)?
    var onStateChange: ((MCPeerID, MCSessionState) -> Void)?

    init(displayName: String) {
        localPeerID = MCPeerID(displayName: displayName)
        session = MCSession(
            peer: localPeerID,
            securityIdentity: nil,
            encryptionPreference: .required
        )
        super.init()
        session.delegate = self
    }

    func send(_ data: Data, to peers: [MCPeerID]) throws {
        guard !peers.isEmpty else { return }
        try session.send(data, toPeers: peers, with: .reliable)
    }

    func disconnect() {
        session.disconnect()
        connectedPeers = []
    }
}

extension PeerSession: MCSessionDelegate {
    nonisolated func session(
        _ session: MCSession,
        peer peerID: MCPeerID,
        didChange state: MCSessionState
    ) {
        let peer = MultipeerDelegateValue(value: peerID)
        let peers = MultipeerDelegateValue(value: session.connectedPeers)
        Task { @MainActor [weak self] in
            guard let self else { return }
            connectedPeers = peers.value
            onStateChange?(peer.value, state)
        }
    }

    nonisolated func session(
        _ session: MCSession,
        didReceive data: Data,
        fromPeer peerID: MCPeerID
    ) {
        let peer = MultipeerDelegateValue(value: peerID)
        Task { @MainActor [weak self] in
            self?.onData?(data, peer.value)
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
