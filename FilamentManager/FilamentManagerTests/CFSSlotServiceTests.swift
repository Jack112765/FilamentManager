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

    @Test("CFS 视图模型可根据外部遥测自动匹配库存耗材并一键入库绑定")
    func matchesExternalTelemetryAndCreatesSpool() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let service = CFSSlotService(context: container.mainContext)
        let whiteSpool = try inventory.createSpool(
            SpoolDraft(
                brand: "eSUN",
                productLine: "PLA+",
                materialType: .pla,
                colorName: "白色",
                colorHex: "#F5F5F5",
                diameterMM: 1.75,
                densityGPerCM3: 1.24,
                nominalNetWeightG: 1_000,
                remainingWeightG: 800,
                emptySpoolWeightG: nil,
                lotNumber: "",
                notes: ""
            ),
            operationID: UUID()
        )
        let viewModel = CFSViewModel(service: service, inventory: inventory)
        let telemetry = CFSBoxTelemetry(
            isConnected: true,
            temperatureCelsius: 26,
            humidityPercent: 42,
            firmwareVersion: "1.5.3",
            slots: [
                ExternalCFSSlot(slotIndex: 0, isPresent: true, material: "PLA", colorHex: "#26EEEE"),
                ExternalCFSSlot(slotIndex: 1, isPresent: true, material: "PLA", colorHex: "#FFFFFF"),
                ExternalCFSSlot(slotIndex: 2, isPresent: false),
                ExternalCFSSlot(slotIndex: 3, isPresent: false)
            ]
        )

        viewModel.refresh(externalAvailability: .verified(telemetry))

        #expect(viewModel.slots[0].suggestedSpool == nil)
        #expect(viewModel.slots[1].suggestedSpool?.id == whiteSpool.id)
        #expect(viewModel.hasPendingSuggestions)

        let appliedCount = try viewModel.applySuggestedBindings()
        #expect(appliedCount == 1)
        #expect(try service.assignment(for: 1)?.spoolID == whiteSpool.id)

        try viewModel.createSpoolAndAssign(
            for: telemetry.slots[0],
            brand: "Creality",
            nominalWeightG: 1_000
        )
        let boundA1 = try #require(try service.assignment(for: 0)?.spoolID)
        let createdSpool = try #require(try inventory.spool(id: boundA1))
        #expect(createdSpool.brand == "Creality")
        #expect(createdSpool.colorHex == "#26EEEE")
        #expect(createdSpool.colorName == "青色")
    }

    @Test("一键同步 CFS 首次自动建卷绑定并支持幂等复同步")
    func oneClickSyncCreatesMissingSpoolsAndIsIdempotent() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let service = CFSSlotService(context: container.mainContext)
        let viewModel = CFSViewModel(service: service, inventory: inventory)
        let telemetry = CFSBoxTelemetry(
            isConnected: true,
            temperatureCelsius: 26,
            humidityPercent: 42,
            firmwareVersion: "1.5.3",
            slots: [
                ExternalCFSSlot(slotIndex: 0, isPresent: true, material: "PLA", colorHex: "#26EEEE"),
                ExternalCFSSlot(slotIndex: 1, isPresent: true, material: "PLA", colorHex: "#FFFFFF"),
                ExternalCFSSlot(slotIndex: 2, isPresent: true, material: "PLA", colorHex: "#000000"),
                ExternalCFSSlot(slotIndex: 3, isPresent: true, material: "PLA", colorHex: "#8A43FF")
            ]
        )

        let firstSummary = try viewModel.syncWithTelemetry(telemetry)
        #expect(firstSummary.createdSpoolCount == 4)
        #expect(firstSummary.matchedExistingCount == 0)
        #expect(try inventory.activeSpools().count == 4)
        let a1SpoolID = try #require(try service.assignment(for: 0)?.spoolID)
        let a1Spool = try #require(try inventory.spool(id: a1SpoolID))
        #expect(a1Spool.colorName == "青色")

        try inventory.calibrate(id: a1SpoolID, netWeightG: 750, operationID: UUID())
        let secondSummary = try viewModel.syncWithTelemetry(telemetry)

        #expect(secondSummary.unchangedCount == 4)
        #expect(secondSummary.createdSpoolCount == 0)
        #expect(secondSummary.matchedExistingCount == 0)
        #expect(try inventory.activeSpools().count == 4)
        #expect(try inventory.spool(id: a1SpoolID)?.remainingWeightG == 750)
    }

    @Test("一键同步 CFS 可处理跨槽对调与空槽自动解绑")
    func oneClickSyncHandlesSwappedSlotsAndEmptyUnassign() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let service = CFSSlotService(context: container.mainContext)
        let viewModel = CFSViewModel(service: service, inventory: inventory)
        let initialTelemetry = CFSBoxTelemetry(
            isConnected: true,
            temperatureCelsius: 26,
            humidityPercent: 42,
            firmwareVersion: "1.5.3",
            slots: [
                ExternalCFSSlot(slotIndex: 0, isPresent: true, material: "PLA", colorHex: "#26EEEE"),
                ExternalCFSSlot(slotIndex: 1, isPresent: true, material: "PLA", colorHex: "#FFFFFF"),
                ExternalCFSSlot(slotIndex: 2, isPresent: true, material: "PLA", colorHex: "#000000"),
                ExternalCFSSlot(slotIndex: 3, isPresent: true, material: "PLA", colorHex: "#8A43FF")
            ]
        )
        _ = try viewModel.syncWithTelemetry(initialTelemetry)
        let originalA1 = try #require(try service.assignment(for: 0)?.spoolID)
        let originalA2 = try #require(try service.assignment(for: 1)?.spoolID)
        let originalA3 = try #require(try service.assignment(for: 2)?.spoolID)

        let swappedTelemetry = CFSBoxTelemetry(
            isConnected: true,
            temperatureCelsius: 26,
            humidityPercent: 42,
            firmwareVersion: "1.5.3",
            slots: [
                ExternalCFSSlot(slotIndex: 0, isPresent: true, material: "PLA", colorHex: "#FFFFFF"),
                ExternalCFSSlot(slotIndex: 1, isPresent: true, material: "PLA", colorHex: "#26EEEE"),
                ExternalCFSSlot(slotIndex: 2, isPresent: true, material: "PLA", colorHex: "#000000"),
                ExternalCFSSlot(slotIndex: 3, isPresent: false)
            ]
        )

        let summary = try viewModel.syncWithTelemetry(swappedTelemetry)

        #expect(summary.unchangedCount == 1)
        #expect(summary.matchedExistingCount == 2)
        #expect(summary.createdSpoolCount == 0)
        #expect(summary.unassignedEmptyCount == 1)
        #expect(try service.assignment(for: 0)?.spoolID == originalA2)
        #expect(try service.assignment(for: 1)?.spoolID == originalA1)
        #expect(try service.assignment(for: 2)?.spoolID == originalA3)
        #expect(try service.assignment(for: 3)?.spoolID == nil)
        #expect(try inventory.activeSpools().count == 4)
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
