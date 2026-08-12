import Foundation
import Testing
@testable import FilamentManager

@MainActor
@Suite("打印任务导入")
struct PrintJobImportCoordinatorTests {
    @Test("标准 Moonraker 只有总长度时建立待确认任务且不重复")
    func importsTotalOnlyOnce() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let coordinator = PrintJobImportCoordinator(
            printerID: UUID(),
            jobs: JobRepository(context: container.mainContext),
            inventory: InventoryRepository(context: container.mainContext),
            slots: CFSSlotService(context: container.mainContext)
        )

        coordinator.process(.printingSample)
        coordinator.process(.completedSample)
        coordinator.process(.completedSample)

        let jobs = try JobRepository(context: container.mainContext).recentJobs()
        #expect(jobs.count == 1)
        #expect(jobs.first?.importState == .pendingConfirmation)
    }

    @Test("可信分槽用量完成时分别扣减")
    func deductsVerifiedPerSlotUsage() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let first = try inventory.createSpool(.spool(color: "红"), operationID: UUID())
        let second = try inventory.createSpool(.spool(color: "蓝"), operationID: UUID())
        let slots = CFSSlotService(context: container.mainContext)
        try slots.assign(spoolID: first.id, to: 0, operationID: UUID())
        try slots.assign(spoolID: second.id, to: 1, operationID: UUID())
        let coordinator = PrintJobImportCoordinator(
            printerID: UUID(),
            jobs: JobRepository(context: container.mainContext),
            inventory: inventory,
            slots: slots
        )

        coordinator.process(.printingSample)
        coordinator.process(
            PrinterSnapshot(
                filename: "multicolor.gcode",
                status: .complete,
                totalDurationSeconds: 100,
                printDurationSeconds: 90,
                filamentUsedMM: 6_000,
                progress: 1,
                receivedAt: Date(timeIntervalSince1970: 200),
                verifiedPerSlotUsage: [
                    SlotUsage(slotIndex: 0, weightG: 10),
                    SlotUsage(slotIndex: 1, weightG: 20)
                ]
            )
        )

        #expect(first.remainingWeightG == 990)
        #expect(second.remainingWeightG == 980)
    }
}

private extension PrinterSnapshot {
    static let printingSample = PrinterSnapshot(
        filename: "multicolor.gcode",
        status: .printing,
        totalDurationSeconds: 10,
        printDurationSeconds: 8,
        filamentUsedMM: 500,
        progress: 0.1,
        receivedAt: Date(timeIntervalSince1970: 100),
        verifiedPerSlotUsage: []
    )

    static let completedSample = PrinterSnapshot(
        filename: "multicolor.gcode",
        status: .complete,
        totalDurationSeconds: 100,
        printDurationSeconds: 90,
        filamentUsedMM: 6_000,
        progress: 1,
        receivedAt: Date(timeIntervalSince1970: 200),
        verifiedPerSlotUsage: []
    )
}

private extension SpoolDraft {
    static func spool(color: String) -> SpoolDraft {
        SpoolDraft(
            brand: "Test",
            productLine: "PLA",
            materialType: .pla,
            colorName: color,
            colorHex: "#FF0000",
            diameterMM: 1.75,
            densityGPerCM3: 1.24,
            nominalNetWeightG: 1_000,
            remainingWeightG: 1_000,
            emptySpoolWeightG: nil,
            lotNumber: "",
            notes: ""
        )
    }
}

