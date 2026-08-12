import Foundation
import Testing
@testable import FilamentManager

@MainActor
@Suite("CFS 槽位")
struct CFSSlotServiceTests {
    @Test("只接受 A1 到 A4")
    func rejectsInvalidSlot() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let service = CFSSlotService(context: container.mainContext)

        #expect(throws: CFSSlotError.invalidSlot) {
            try service.assign(spoolID: UUID(), to: 4, operationID: UUID())
        }
    }

    @Test("耗材换槽时旧槽位自动解除")
    func movesSpoolBetweenSlots() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.validSample, operationID: UUID())
        let service = CFSSlotService(context: container.mainContext)

        try service.assign(spoolID: spool.id, to: 0, operationID: UUID())
        try service.assign(spoolID: spool.id, to: 2, operationID: UUID())

        #expect(try service.assignment(for: 0)?.spoolID == nil)
        #expect(try service.assignment(for: 2)?.spoolID == spool.id)
    }

    @Test("不能绑定空卷")
    func rejectsEmptySpool() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.validSample, operationID: UUID())
        try inventory.calibrate(id: spool.id, netWeightG: 0, operationID: UUID())
        let service = CFSSlotService(context: container.mainContext)

        #expect(throws: CFSSlotError.ineligibleSpool) {
            try service.assign(spoolID: spool.id, to: 0, operationID: UUID())
        }
    }
}

private extension SpoolDraft {
    static let validSample = SpoolDraft(
        brand: "Creality",
        productLine: "Hyper PLA",
        materialType: .pla,
        colorName: "蓝色",
        colorHex: "#2F80ED",
        diameterMM: 1.75,
        densityGPerCM3: 1.24,
        nominalNetWeightG: 1_000,
        remainingWeightG: 900,
        emptySpoolWeightG: 245,
        lotNumber: "",
        notes: ""
    )
}
