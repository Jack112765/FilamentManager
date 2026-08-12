import Foundation
import Testing
@testable import FilamentManager

@MainActor
@Suite("本地数据库")
struct PersistenceTests {
    @Test("创建、校准和归档耗材")
    func spoolLifecycle() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = InventoryRepository(context: container.mainContext)
        let spool = try repository.createSpool(
            SpoolDraft(
                brand: "Creality",
                productLine: "Hyper PLA",
                materialType: .pla,
                colorName: "黑色",
                colorHex: "#111111",
                diameterMM: 1.75,
                densityGPerCM3: 1.24,
                nominalNetWeightG: 1_000,
                remainingWeightG: 1_000,
                emptySpoolWeightG: 245,
                lotNumber: "",
                notes: ""
            ),
            operationID: UUID()
        )

        #expect(try repository.activeSpools().map(\.id) == [spool.id])

        try repository.calibrate(id: spool.id, netWeightG: 438.25, operationID: UUID())
        #expect(spool.remainingWeightG == 438.25)

        try repository.archive(id: spool.id, operationID: UUID())
        #expect(try repository.activeSpools().isEmpty)
    }

    @Test("同一个操作编号只应用一次")
    func operationIsIdempotent() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = InventoryRepository(context: container.mainContext)
        let operationID = UUID()
        let draft = SpoolDraft.sample

        _ = try repository.createSpool(draft, operationID: operationID)
        _ = try repository.createSpool(draft, operationID: operationID)

        #expect(try repository.activeSpools().count == 1)
    }

    @Test("打印任务外部编号去重")
    func externalJobKeyIsIdempotent() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = JobRepository(context: container.mainContext)
        let first = try repository.upsertJob(.sample, operationID: UUID())
        let second = try repository.upsertJob(.sample, operationID: UUID())

        #expect(first.id == second.id)
        #expect(try repository.recentJobs().count == 1)
    }

    @Test("编辑耗材保留身份并记录新版本")
    func editsSpoolInPlace() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let repository = InventoryRepository(context: container.mainContext)
        let spool = try repository.createSpool(.sample, operationID: UUID())
        var edited = SpoolDraft.sample
        edited.brand = "Polymaker"
        edited.remainingWeightG = 612.5

        try repository.replaceSpool(id: spool.id, with: edited, operationID: UUID())

        #expect(spool.brand == "Polymaker")
        #expect(spool.remainingWeightG == 612.5)
        #expect(spool.version == 2)
    }

    @Test("确认打印用量重复调用只扣减一次")
    func confirmedUsageIsAtomicAndIdempotent() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.sample, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())

        try jobs.confirmUsage(jobID: job.id, spoolID: spool.id, actualWeightG: 20)
        try jobs.confirmUsage(jobID: job.id, spoolID: spool.id, actualWeightG: 20)

        #expect(spool.remainingWeightG == 780)
        #expect(job.importState == .confirmed)
        let usages = try jobs.usages(jobID: job.id)
        #expect(usages.count == 1)
        #expect(usages.first?.spoolID == spool.id)
        #expect(usages.first?.deductionState == .applied)
    }

    @Test("暂存多卷关联不会扣库存并会替换已移除的分配")
    func savesPendingAllocationsWithoutDeduction() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.sample, operationID: UUID())
        var secondDraft = SpoolDraft.sample
        secondDraft.colorName = "红色"
        secondDraft.colorHex = "#FF0000"
        let secondSpool = try inventory.createSpool(secondDraft, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())

        try jobs.savePendingAllocations(
            jobID: job.id,
            mode: .multi,
            allocations: [
                FilamentAllocation(slotIndex: 0, spoolID: firstSpool.id, weightG: 12),
                FilamentAllocation(slotIndex: 1, spoolID: secondSpool.id, weightG: 8)
            ]
        )

        let firstSave = try jobs.usages(jobID: job.id)
        #expect(firstSpool.remainingWeightG == 800)
        #expect(secondSpool.remainingWeightG == 800)
        #expect(job.colorMode == .multi)
        #expect(firstSave.map(\.slotIndex) == [0, 1])
        #expect(firstSave.map(\.deductionState) == [.pending, .pending])
        #expect(firstSave[0].id == StableUUID.make(
            namespace: "job-filament-usage",
            value: "\(job.id.uuidString.lowercased()):0"
        ))

        try jobs.savePendingAllocations(
            jobID: job.id,
            mode: .single,
            allocations: [
                FilamentAllocation(slotIndex: 0, spoolID: firstSpool.id, weightG: 15)
            ]
        )

        let replacement = try jobs.usages(jobID: job.id)
        #expect(job.colorMode == .single)
        #expect(replacement.count == 1)
        #expect(replacement.first?.spoolID == firstSpool.id)
        #expect(replacement.first?.estimatedWeightG == 15)
        #expect(firstSpool.remainingWeightG == 800)
        #expect(secondSpool.remainingWeightG == 800)
    }

    @Test("确认事务中途失败会回滚库存、用量和任务")
    func confirmedUsageRollsBackOnFailure() throws {
        enum InjectedFailure: Error { case stop }
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.sample, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())

        #expect(throws: InjectedFailure.self) {
            try jobs.confirmUsage(
                jobID: job.id,
                spoolID: spool.id,
                actualWeightG: 20,
                beforeCommit: { throw InjectedFailure.stop }
            )
        }

        #expect(spool.remainingWeightG == 800)
        #expect(job.importState == .pendingConfirmation)
        #expect(try jobs.usages(jobID: job.id).isEmpty)
    }

    @Test("多卷确认会分别扣减且无需等于 OCR 总量")
    func confirmsMultipleAllocationsWithIndependentWeights() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.sample, operationID: UUID())
        var secondDraft = SpoolDraft.sample
        secondDraft.colorName = "蓝色"
        secondDraft.colorHex = "#0000FF"
        let secondSpool = try inventory.createSpool(secondDraft, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())
        let allocations = [
            FilamentAllocation(slotIndex: 0, spoolID: firstSpool.id, weightG: 20),
            FilamentAllocation(slotIndex: 1, spoolID: secondSpool.id, weightG: 30)
        ]

        try jobs.confirmAllocations(jobID: job.id, mode: .multi, allocations: allocations)

        #expect(firstSpool.remainingWeightG == 780)
        #expect(secondSpool.remainingWeightG == 770)
        #expect(job.importState == .confirmed)
        #expect(job.colorMode == .multi)
        let usages = try jobs.usages(jobID: job.id)
        #expect(usages.map(\.slotIndex) == [0, 1])
        #expect(usages.map(\.confirmedWeightG) == [20, 30])
        #expect(usages.map(\.deductionState) == [.applied, .applied])
    }

    @Test("任一耗材不足时多卷确认不会留下部分扣减")
    func rejectsAllAllocationsWhenOneSpoolIsInsufficient() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.sample, operationID: UUID())
        let secondSpool = try inventory.createSpool(.sample, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())

        #expect(throws: JobRepositoryError.insufficientInventory) {
            try jobs.confirmAllocations(
                jobID: job.id,
                mode: .multi,
                allocations: [
                    FilamentAllocation(slotIndex: 0, spoolID: firstSpool.id, weightG: 10),
                    FilamentAllocation(slotIndex: 1, spoolID: secondSpool.id, weightG: 801)
                ]
            )
        }

        #expect(firstSpool.remainingWeightG == 800)
        #expect(secondSpool.remainingWeightG == 800)
        #expect(job.importState == .pendingConfirmation)
        #expect(try jobs.usages(jobID: job.id).isEmpty)
    }

    @Test("重复确认同一组多卷分配只扣减一次")
    func multiAllocationConfirmationIsIdempotent() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.sample, operationID: UUID())
        let secondSpool = try inventory.createSpool(.sample, operationID: UUID())
        let job = try jobs.upsertJob(.sample, operationID: UUID())
        let allocations = [
            FilamentAllocation(slotIndex: 0, spoolID: firstSpool.id, weightG: 11),
            FilamentAllocation(slotIndex: 1, spoolID: secondSpool.id, weightG: 13)
        ]

        try jobs.confirmAllocations(jobID: job.id, mode: .multi, allocations: allocations)
        try jobs.confirmAllocations(jobID: job.id, mode: .multi, allocations: allocations)

        #expect(firstSpool.remainingWeightG == 789)
        #expect(secondSpool.remainingWeightG == 787)
        #expect(try jobs.usages(jobID: job.id).count == 2)
    }
}

private extension SpoolDraft {
    static let sample = SpoolDraft(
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
    )
}

private extension PrintJobDraft {
    static let sample = PrintJobDraft(
        printerID: UUID(),
        externalJobKey: "printer-file-start",
        filename: "benchy.gcode",
        status: .complete,
        startedAt: Date(timeIntervalSince1970: 100),
        endedAt: Date(timeIntervalSince1970: 200),
        printDurationSeconds: 100,
        totalFilamentLengthMM: 2_000,
        totalEstimatedWeightG: 5.96,
        importState: .pendingConfirmation
    )
}
