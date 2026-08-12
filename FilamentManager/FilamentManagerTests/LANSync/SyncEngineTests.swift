import Foundation
import Testing
@testable import FilamentManager

@MainActor
@Suite("同步合并引擎")
struct SyncEngineTests {
    @Test("Mac 对重复操作只分配一次序号")
    func hubAppliesOperationIdempotently() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let hub = SyncEngine(role: .hub, context: container.mainContext, deviceID: UUID())
        let spoolID = UUID()
        let operationID = UUID()
        let operation = OperationDTO(
            operationID: operationID,
            deviceID: UUID(),
            kind: InventoryOperationKind.create.rawValue,
            entityID: spoolID,
            baseVersion: 0,
            mutation: .upsertSpool(.sample(id: spoolID)),
            clientCreatedAt: .now,
            hubSequence: nil
        )

        let first = try hub.receiveClientOperations([operation])
        let second = try hub.receiveClientOperations([operation])

        #expect(first.acknowledgedIDs == [operationID])
        #expect(second.acknowledgedIDs == [operationID])
        #expect(try hub.changes(after: 0).count == 1)
    }

    @Test("客户端应用完整快照")
    func clientAppliesSnapshot() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let client = SyncEngine(role: .client, context: container.mainContext, deviceID: UUID())
        let spool = SpoolDTO.sample(id: UUID())

        try client.applySnapshot(
            SyncSnapshot(
                spools: [spool],
                templates: [],
                slots: [],
                jobs: [],
                latestHubSequence: 7
            )
        )

        let inventory = InventoryRepository(context: container.mainContext)
        #expect(try inventory.activeSpools().first?.id == spool.id)
        #expect(client.lastHubSequence == 7)
    }

    @Test("Mac 本地修改会进入有序变化日志")
    func hubSequencesLocalOperations() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let deviceID = UUID()
        let inventory = InventoryRepository(context: container.mainContext, deviceID: deviceID)
        let spool = try inventory.createSpool(.draftSample, operationID: UUID())
        let hub = SyncEngine(role: .hub, context: container.mainContext, deviceID: deviceID)

        let changes = try hub.changes(after: 0)

        #expect(changes.count == 1)
        #expect(changes.first?.entityID == spool.id)
        #expect(changes.first?.hubSequence == 1)
        #expect(changes.first?.mutation != nil)
    }

    @Test("上传确认不会跳过尚未拉取的中心变化")
    func acknowledgmentDoesNotAdvancePullCursor() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let client = SyncEngine(role: .client, context: container.mainContext, deviceID: UUID())

        try client.acknowledge(
            AcknowledgmentDTO(operationIDs: [], latestHubSequence: 12)
        )

        #expect(client.lastHubSequence == 0)
    }

    @Test("两台离线设备导入同一截图后中心只保留一个可同步任务")
    func sameScreenshotFromTwoClientsMergesIdempotently() throws {
        let firstDeviceID = UUID()
        let secondDeviceID = UUID()
        let firstContainer = try ModelContainerFactory.makeInMemory()
        let secondContainer = try ModelContainerFactory.makeInMemory()
        let hubContainer = try ModelContainerFactory.makeInMemory()
        let draft = ScreenshotTaskDraft(
            sourceFingerprint: "shared-sync-image:0",
            filename: "shared.gcode",
            status: .complete,
            startedAt: Date(timeIntervalSince1970: 500),
            endedAt: Date(timeIntervalSince1970: 600),
            printDurationSeconds: 100,
            estimatedWeightText: "5",
            recognizedText: "shared.gcode\n已完成"
        )
        try ScreenshotTaskImportService(
            jobs: JobRepository(context: firstContainer.mainContext, deviceID: firstDeviceID)
        ).importDrafts([draft])
        try ScreenshotTaskImportService(
            jobs: JobRepository(context: secondContainer.mainContext, deviceID: secondDeviceID)
        ).importDrafts([draft])
        let firstClient = SyncEngine(
            role: .client,
            context: firstContainer.mainContext,
            deviceID: firstDeviceID
        )
        let secondClient = SyncEngine(
            role: .client,
            context: secondContainer.mainContext,
            deviceID: secondDeviceID
        )
        let hub = SyncEngine(role: .hub, context: hubContainer.mainContext, deviceID: UUID())

        _ = try hub.receiveClientOperations(firstClient.pendingOperations())
        _ = try hub.receiveClientOperations(secondClient.pendingOperations())

        #expect(try JobRepository(context: hubContainer.mainContext).recentJobs().count == 1)
        let changes = try hub.changes(after: 0)
        #expect(changes.count == 1)
        #expect(changes.allSatisfy { $0.mutation != nil })
    }
}

private extension SpoolDTO {
    static func sample(id: UUID) -> SpoolDTO {
        SpoolDTO(
            id: id,
            brand: "Test",
            productLine: "PLA",
            materialType: "PLA",
            colorName: "绿",
            colorHex: "#00AA66",
            diameterMM: 1.75,
            densityGPerCM3: 1.24,
            nominalWeightMG: 1_000_000,
            remainingWeightMG: 900_000,
            emptySpoolWeightMG: nil,
            lotNumber: "",
            notes: "",
            status: "open",
            createdAt: .now,
            updatedAt: .now,
            version: 1,
            deletedAt: nil
        )
    }
}

private extension SpoolDraft {
    static let draftSample = SpoolDraft(
        brand: "Test",
        productLine: "PLA",
        materialType: .pla,
        colorName: "绿",
        colorHex: "#00AA66",
        diameterMM: 1.75,
        densityGPerCM3: 1.24,
        nominalNetWeightG: 1_000,
        remainingWeightG: 900,
        emptySpoolWeightG: nil,
        lotNumber: "",
        notes: ""
    )
}
