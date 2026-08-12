import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("局域网同步协议")
struct SyncCoreTests {
    @Test("信封编码解码保持字段")
    func envelopeRoundTrip() throws {
        let envelope = SyncEnvelope(
            messageID: UUID(),
            kind: .pushOperations,
            chunkIndex: 0,
            chunkCount: 1,
            payload: Data("hello".utf8)
        )
        let data = try JSONEncoder.sync.encode(envelope)
        #expect(try JSONDecoder.sync.decode(SyncEnvelope.self, from: data) == envelope)
    }

    @Test("大消息分块后可以乱序重组")
    func chunksAndReassembles() throws {
        let data = Data(repeating: 0xAB, count: 600_000)
        let chunks = try SyncChunker.chunk(payload: data, messageID: UUID())
        #expect(chunks.count == 3)
        #expect(try SyncChunker.reassemble(chunks.reversed()) == data)
    }

    @Test("拒绝超过十 MiB 的快照")
    func rejectsOversizedSnapshot() {
        #expect(throws: SyncChunkError.payloadTooLarge) {
            try SyncChunker.chunk(
                payload: Data(repeating: 0, count: 10 * 1_024 * 1_024 + 1),
                messageID: UUID()
            )
        }
    }

    @Test("配对码为六位、五分钟过期且只能用一次")
    func pairingCodeLifecycle() {
        let start = Date(timeIntervalSince1970: 1_000)
        var service = PairingCode(now: start, digits: [1, 2, 3, 4, 5, 6])
        #expect(service.code == "123456")
        #expect(service.consume("000000", now: start) == false)
        #expect(service.consume("123456", now: start.addingTimeInterval(299)) == true)
        #expect(service.consume("123456", now: start.addingTimeInterval(299)) == false)

        let expired = PairingCode(now: start, digits: [6, 5, 4, 3, 2, 1])
        #expect(expired.isValid("654321", now: start.addingTimeInterval(301)) == false)
    }

    @Test("旧版任务载荷缺少打印颜色模式时仍可解码")
    func decodesLegacyJobWithoutColorMode() throws {
        let data = Data(
            """
            {
              "id":"00000000-0000-0000-0000-000000000001",
              "printerID":"00000000-0000-0000-0000-000000000002",
              "externalJobKey":"legacy-job",
              "filename":"legacy.gcode",
              "status":"complete",
              "startedAt":"2026-08-12T10:00:00Z",
              "printDurationSeconds":60,
              "importState":"pendingConfirmation",
              "updatedAt":"2026-08-12T10:01:00Z",
              "version":1
            }
            """.utf8
        )

        let decoded = try JSONDecoder.sync.decode(JobDTO.self, from: data)

        #expect(decoded.colorMode == nil)
    }
}
