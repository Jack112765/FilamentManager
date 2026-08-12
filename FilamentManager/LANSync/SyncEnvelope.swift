import Foundation

enum SyncProtocolError: Error, Equatable {
    case incompatibleVersion(Int)
}

struct SyncEnvelope: Codable, Equatable, Sendable {
    static let currentProtocolVersion = 1

    let protocolVersion: Int
    let messageID: UUID
    let kind: SyncMessageKind
    let chunkIndex: Int
    let chunkCount: Int
    let payload: Data

    init(
        protocolVersion: Int = currentProtocolVersion,
        messageID: UUID,
        kind: SyncMessageKind,
        chunkIndex: Int,
        chunkCount: Int,
        payload: Data
    ) {
        self.protocolVersion = protocolVersion
        self.messageID = messageID
        self.kind = kind
        self.chunkIndex = chunkIndex
        self.chunkCount = chunkCount
        self.payload = payload
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let version = try container.decode(Int.self, forKey: .protocolVersion)
        guard version == Self.currentProtocolVersion else {
            throw SyncProtocolError.incompatibleVersion(version)
        }
        protocolVersion = version
        messageID = try container.decode(UUID.self, forKey: .messageID)
        kind = try container.decode(SyncMessageKind.self, forKey: .kind)
        chunkIndex = try container.decode(Int.self, forKey: .chunkIndex)
        chunkCount = try container.decode(Int.self, forKey: .chunkCount)
        payload = try container.decode(Data.self, forKey: .payload)
    }
}

