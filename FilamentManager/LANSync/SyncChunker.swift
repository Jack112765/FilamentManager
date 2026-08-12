import Foundation

enum SyncChunkError: Error, Equatable {
    case payloadTooLarge
    case missingChunk
    case mismatchedMessage
    case duplicateChunk
}

struct SyncChunk: Codable, Equatable, Sendable {
    let messageID: UUID
    let index: Int
    let count: Int
    let payload: Data
}

enum SyncChunker {
    static let maximumChunkBytes = 256 * 1_024
    static let maximumPayloadBytes = 10 * 1_024 * 1_024

    static func chunk(payload: Data, messageID: UUID) throws -> [SyncChunk] {
        guard payload.count <= maximumPayloadBytes else { throw SyncChunkError.payloadTooLarge }
        let count = max(1, Int(ceil(Double(payload.count) / Double(maximumChunkBytes))))
        return (0..<count).map { index in
            let lower = index * maximumChunkBytes
            let upper = min(lower + maximumChunkBytes, payload.count)
            return SyncChunk(
                messageID: messageID,
                index: index,
                count: count,
                payload: payload.subdata(in: lower..<upper)
            )
        }
    }

    static func reassemble<S: Sequence>(_ chunks: S) throws -> Data where S.Element == SyncChunk {
        let values = Array(chunks)
        guard let first = values.first else { throw SyncChunkError.missingChunk }
        guard values.allSatisfy({
            $0.messageID == first.messageID && $0.count == first.count
        }) else {
            throw SyncChunkError.mismatchedMessage
        }
        let indexes = Set(values.map(\.index))
        guard indexes.count == values.count else { throw SyncChunkError.duplicateChunk }
        guard values.count == first.count, indexes == Set(0..<first.count) else {
            throw SyncChunkError.missingChunk
        }
        return values.sorted { $0.index < $1.index }.reduce(into: Data()) {
            $0.append($1.payload)
        }
    }
}

