import Foundation
import MultipeerConnectivity
import Observation

@MainActor
@Observable
final class LANSyncCoordinator {
    let role: SyncRole
    let peerSession: PeerSession
    let pairing: PairingService
    let engine: SyncEngine
    private(set) var lastSyncAt: Date?
    private(set) var statusText = "未连接"
    private(set) var queuedOperationCount = 0
    private(set) var authorizedPeers: Set<MCPeerID> = []
    private var receivedChunks: [UUID: [SyncChunk]] = [:]
    private var chunkReceivedAt: [UUID: Date] = [:]
    private var pendingPairingCode: String?
    private var automaticSyncTask: Task<Void, Never>?
    private var syncStartedAt: Date?

    init(
        role: SyncRole,
        peerSession: PeerSession,
        pairing: PairingService,
        engine: SyncEngine
    ) {
        self.role = role
        self.peerSession = peerSession
        self.pairing = pairing
        self.engine = engine
        peerSession.onData = { [weak self] data, peer in
            self?.receive(data, from: peer)
        }
        peerSession.onStateChange = { [weak self] peer, state in
            self?.stateChanged(peer: peer, state: state)
        }
        updateQueueCount()
    }

    func pair(with code: String, hub: DiscoveredHub) {
        pendingPairingCode = code
        if peerSession.connectedPeers.contains(hub.peerID) {
            sendPairRequest(to: hub.peerID)
        }
    }

    func startAutomaticSync() {
        guard role == .client, automaticSyncTask == nil else { return }
        automaticSyncTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self else { return }
                if let startedAt = syncStartedAt, Date.now.timeIntervalSince(startedAt) < 30 {
                    continue
                }
                synchronizeAll()
            }
        }
    }

    func stopAutomaticSync() {
        automaticSyncTask?.cancel()
        automaticSyncTask = nil
    }

    func synchronizeAll() {
        // 仅客户端主动发起同步；Mac Hub 端仅响应远端请求并维护队列统计
        guard role == .client else {
            updateQueueCount()
            return
        }
        for peer in authorizedPeers where peerSession.connectedPeers.contains(peer) {
            synchronize(with: peer)
        }
    }

    func synchronize(with peer: MCPeerID) {
        guard role == .client, authorizedPeers.contains(peer) else { return }
        syncStartedAt = .now
        do {
            let pending = try engine.pendingOperations()
            queuedOperationCount = pending.count
            if !pending.isEmpty {
                try send(kind: .pushOperations, value: pending, to: peer)
            } else if engine.lastHubSequence == 0 {
                try sendRaw(kind: .snapshotRequest, payload: Data(), to: peer)
            } else {
                try send(
                    kind: .pullChanges,
                    value: PullChangesDTO(afterSequence: engine.lastHubSequence),
                    to: peer
                )
            }
        } catch {
            syncStartedAt = nil
            statusText = "同步失败：\(error.localizedDescription)"
        }
    }

    func forgetHub(_ hubName: String) {
        try? pairing.forgetHub(hubName: hubName)
        authorizedPeers.subtract(authorizedPeers.filter { $0.displayName == hubName })
        engine.resetCheckpoint()
        syncStartedAt = nil
        peerSession.disconnect()
        statusText = "未连接"
    }

    private func stateChanged(peer: MCPeerID, state: MCSessionState) {
        switch state {
        case .connected:
            statusText = "已连接，正在验证"
            if role == .client { sendPairRequest(to: peer) }
        case .connecting:
            statusText = "正在连接"
        case .notConnected:
            authorizedPeers.remove(peer)
            syncStartedAt = nil
            statusText = "未连接"
        @unknown default:
            statusText = "未知状态"
        }
    }

    private func sendPairRequest(to peer: MCPeerID) {
        let request = PairRequestDTO(
            deviceID: DeviceIdentity.current,
            deviceName: peerSession.localPeerID.displayName,
            code: pendingPairingCode,
            trustedToken: pairing.savedHubToken(hubName: peer.displayName)
        )
        try? send(kind: .pairRequest, value: request, to: peer)
    }

    private func receive(_ data: Data, from peer: MCPeerID) {
        do {
            let now = Date.now
            let expiredIDs = chunkReceivedAt.filter { now.timeIntervalSince($0.value) > 60 }.map(\.key)
            for messageID in expiredIDs {
                receivedChunks.removeValue(forKey: messageID)
                chunkReceivedAt.removeValue(forKey: messageID)
            }

            let envelope = try JSONDecoder.sync.decode(SyncEnvelope.self, from: data)
            guard envelope.chunkCount > 0,
                  envelope.chunkIndex >= 0,
                  envelope.chunkIndex < envelope.chunkCount
            else {
                throw SyncChunkError.missingChunk
            }
            if !authorizedPeers.contains(peer) {
                guard (envelope.kind == .pairRequest || envelope.kind == .pairResponse),
                      envelope.chunkCount == 1
                else { return }
            }

            let chunk = SyncChunk(
                messageID: envelope.messageID,
                index: envelope.chunkIndex,
                count: envelope.chunkCount,
                payload: envelope.payload
            )
            if chunkReceivedAt[envelope.messageID] == nil {
                chunkReceivedAt[envelope.messageID] = now
            }
            receivedChunks[envelope.messageID, default: []].append(chunk)
            guard receivedChunks[envelope.messageID]?.count == envelope.chunkCount else { return }
            chunkReceivedAt.removeValue(forKey: envelope.messageID)
            let payload = try SyncChunker.reassemble(receivedChunks.removeValue(forKey: envelope.messageID) ?? [])
            try handle(kind: envelope.kind, payload: payload, peer: peer)
        } catch {
            syncStartedAt = nil
            statusText = "协议错误：\(error.localizedDescription)"
        }
    }

    private func handle(kind: SyncMessageKind, payload: Data, peer: MCPeerID) throws {
        if kind == .pairRequest, role == .hub {
            let request = try JSONDecoder.sync.decode(PairRequestDTO.self, from: payload)
            let response = pairing.evaluate(request)
            if response.accepted {
                authorizedPeers.insert(peer)
                statusText = "已配对 \(peer.displayName)"
            }
            try send(kind: .pairResponse, value: response, to: peer)
            return
        }
        if kind == .pairResponse, role == .client {
            let response = try JSONDecoder.sync.decode(PairResponseDTO.self, from: payload)
            statusText = response.message
            guard response.accepted, let token = response.trustedToken else { return }
            try pairing.saveHubToken(token, hubName: peer.displayName)
            authorizedPeers.insert(peer)
            pendingPairingCode = nil
            synchronize(with: peer)
            return
        }
        guard authorizedPeers.contains(peer) else { return }

        switch (role, kind) {
        case (.hub, .snapshotRequest):
            try send(kind: .snapshot, value: engine.makeSnapshot(), to: peer)
            lastSyncAt = .now
            statusText = "已向 \(peer.displayName) 发送全量数据"
        case (.client, .snapshot):
            try engine.applySnapshot(JSONDecoder.sync.decode(SyncSnapshot.self, from: payload))
            finishSync()
        case (.hub, .pushOperations):
            let incoming = try JSONDecoder.sync.decode([OperationDTO].self, from: payload)
            let result = try engine.receiveClientOperations(incoming)
            try send(
                kind: .acknowledgment,
                value: AcknowledgmentDTO(
                    operationIDs: result.acknowledgedIDs,
                    latestHubSequence: result.latestHubSequence
                ),
                to: peer
            )
            lastSyncAt = .now
            statusText = incoming.isEmpty ? "已与 \(peer.displayName) 对齐" : "已接收 \(peer.displayName) 的 \(incoming.count) 条变更"
        case (.client, .acknowledgment):
            let ack = try JSONDecoder.sync.decode(AcknowledgmentDTO.self, from: payload)
            try engine.acknowledge(ack)
            updateQueueCount()
            try send(
                kind: .pullChanges,
                value: PullChangesDTO(afterSequence: engine.lastHubSequence),
                to: peer
            )
        case (.hub, .pullChanges):
            let request = try JSONDecoder.sync.decode(PullChangesDTO.self, from: payload)
            let changes = try engine.changes(after: request.afterSequence)
            let latest = changes.compactMap(\.hubSequence).max() ?? request.afterSequence
            try send(
                kind: .changes,
                value: ChangesDTO(operations: changes, latestHubSequence: latest),
                to: peer
            )
            lastSyncAt = .now
            statusText = changes.isEmpty ? "已与 \(peer.displayName) 同步" : "已向 \(peer.displayName) 下发 \(changes.count) 条变更"
        case (.client, .changes):
            try engine.applyChanges(JSONDecoder.sync.decode(ChangesDTO.self, from: payload))
            finishSync()
        default:
            break
        }
    }

    private func send<Value: Encodable>(
        kind: SyncMessageKind,
        value: Value,
        to peer: MCPeerID
    ) throws {
        try sendRaw(kind: kind, payload: JSONEncoder.sync.encode(value), to: peer)
    }

    private func sendRaw(kind: SyncMessageKind, payload: Data, to peer: MCPeerID) throws {
        let messageID = UUID()
        let chunks = try SyncChunker.chunk(payload: payload, messageID: messageID)
        for chunk in chunks {
            let envelope = SyncEnvelope(
                messageID: messageID,
                kind: kind,
                chunkIndex: chunk.index,
                chunkCount: chunk.count,
                payload: chunk.payload
            )
            try peerSession.send(JSONEncoder.sync.encode(envelope), to: [peer])
        }
    }

    private func finishSync() {
        syncStartedAt = nil
        lastSyncAt = .now
        statusText = "同步完成"
        updateQueueCount()
    }

    private func updateQueueCount() {
        queuedOperationCount = (try? engine.pendingOperations().count) ?? 0
    }
}
