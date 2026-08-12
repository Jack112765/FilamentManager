import MultipeerConnectivity
import Observation

struct DiscoveredHub: Identifiable, Equatable {
    let peerID: MCPeerID
    var id: String { peerID.displayName }

    static func == (lhs: DiscoveredHub, rhs: DiscoveredHub) -> Bool {
        lhs.peerID == rhs.peerID
    }
}

@MainActor
@Observable
final class MobileHubBrowser: NSObject, MCNearbyServiceBrowserDelegate {
    private let peerSession: PeerSession
    private let browser: MCNearbyServiceBrowser
    private(set) var hubs: [DiscoveredHub] = []
    var onHubFound: ((DiscoveredHub) -> Void)?

    init(peerSession: PeerSession) {
        self.peerSession = peerSession
        browser = MCNearbyServiceBrowser(
            peer: peerSession.localPeerID,
            serviceType: MacHubAdvertiser.serviceType
        )
        super.init()
        browser.delegate = self
    }

    func start() { browser.startBrowsingForPeers() }
    func stop() { browser.stopBrowsingForPeers() }

    func connect(_ hub: DiscoveredHub) {
        guard !peerSession.connectedPeers.contains(hub.peerID) else { return }
        browser.invitePeer(
            hub.peerID,
            to: peerSession.session,
            withContext: nil,
            timeout: 20
        )
    }

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        foundPeer peerID: MCPeerID,
        withDiscoveryInfo info: [String: String]?
    ) {
        guard info?["role"] == "hub" else { return }
        let peer = MultipeerDelegateValue(value: peerID)
        Task { @MainActor [weak self] in
            guard let self, !hubs.contains(where: { $0.peerID == peer.value }) else { return }
            let hub = DiscoveredHub(peerID: peer.value)
            hubs.append(hub)
            onHubFound?(hub)
        }
    }

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        lostPeer peerID: MCPeerID
    ) {
        let peer = MultipeerDelegateValue(value: peerID)
        Task { @MainActor [weak self] in
            self?.hubs.removeAll { $0.peerID == peer.value }
        }
    }

    nonisolated func browser(
        _ browser: MCNearbyServiceBrowser,
        didNotStartBrowsingForPeers error: Error
    ) {}
}
