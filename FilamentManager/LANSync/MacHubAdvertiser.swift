import MultipeerConnectivity

@MainActor
final class MacHubAdvertiser: NSObject, MCNearbyServiceAdvertiserDelegate {
    static let serviceType = "filamenthub"
    private let peerSession: PeerSession
    private let advertiser: MCNearbyServiceAdvertiser

    init(peerSession: PeerSession) {
        self.peerSession = peerSession
        advertiser = MCNearbyServiceAdvertiser(
            peer: peerSession.localPeerID,
            discoveryInfo: ["role": "hub"],
            serviceType: Self.serviceType
        )
        super.init()
        advertiser.delegate = self
    }

    func start() { advertiser.startAdvertisingPeer() }
    func stop() { advertiser.stopAdvertisingPeer() }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didReceiveInvitationFromPeer peerID: MCPeerID,
        withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let handler = MultipeerDelegateValue(value: invitationHandler)
        Task { @MainActor [weak self] in
            handler.value(true, self?.peerSession.session)
        }
    }

    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser,
        didNotStartAdvertisingPeer error: Error
    ) {}
}
