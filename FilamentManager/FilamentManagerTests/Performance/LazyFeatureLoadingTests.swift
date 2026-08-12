import Foundation
import Testing
@testable import FilamentManager

@MainActor
@Suite("首屏延迟加载")
struct LazyFeatureLoadingTests {
    @Test("功能 ViewModel 初始化时不读取数据库")
    func viewModelsDeferDatabaseReadsUntilRefresh() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let templates = TemplateRepository(context: container.mainContext)
        let slots = CFSSlotService(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        _ = try inventory.createSpool(.performanceSample, operationID: UUID())
        _ = try jobs.upsertJob(.performanceSample, operationID: UUID())

        let inventoryViewModel = InventoryViewModel(
            inventory: inventory,
            templates: templates,
            slots: slots
        )
        let cfsViewModel = CFSViewModel(service: slots, inventory: inventory)
        let jobsViewModel = JobsViewModel(jobs: jobs, inventory: inventory)

        #expect(inventoryViewModel.spools.isEmpty)
        #expect(cfsViewModel.slots.isEmpty)
        #expect(jobsViewModel.jobs.isEmpty)

        inventoryViewModel.refresh()
        cfsViewModel.refresh()
        jobsViewModel.refresh()

        #expect(inventoryViewModel.spools.count == 1)
        #expect(cfsViewModel.slots.count == 4)
        #expect(jobsViewModel.jobs.count == 1)
    }
}

private extension SpoolDraft {
    static let performanceSample = SpoolDraft(
        brand: "Test",
        productLine: "PLA",
        materialType: .pla,
        colorName: "黑色",
        colorHex: "#111111",
        diameterMM: 1.75,
        densityGPerCM3: 1.24,
        nominalNetWeightG: 1_000,
        remainingWeightG: 900,
        emptySpoolWeightG: nil,
        lotNumber: "",
        notes: ""
    )
}

private extension PrintJobDraft {
    static let performanceSample = PrintJobDraft(
        printerID: UUID(),
        externalJobKey: "performance-startup-job",
        filename: "startup.gcode",
        status: .complete,
        startedAt: Date(timeIntervalSince1970: 100),
        endedAt: Date(timeIntervalSince1970: 200),
        printDurationSeconds: 100,
        totalFilamentLengthMM: 2_000,
        totalEstimatedWeightG: 5.96,
        importState: .pendingConfirmation
    )
}
