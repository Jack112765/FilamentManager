import Foundation
import SwiftData
import Testing
@testable import FilamentManager
#if os(iOS)
import UIKit
#endif

@MainActor
struct ScreenshotTaskImportTests {
    @Test("解析中文任务详情中的状态、时长和耗材重量")
    func parsesChineseTaskDetails() throws {
        let drafts = ScreenshotTaskParser.parse(
            lines: [
                "打印详情",
                "彩虹龙.gcode",
                "已完成",
                "开始时间 2026-08-12 14:30",
                "打印时长 1小时20分钟",
                "耗材用量 24.6 g"
            ],
            fingerprint: "image-a",
            now: Date(timeIntervalSince1970: 1_786_521_600)
        )

        let draft = try #require(drafts.first)
        #expect(drafts.count == 1)
        #expect(draft.filename == "彩虹龙.gcode")
        #expect(draft.status == .complete)
        #expect(draft.printDurationSeconds == 4_800)
        #expect(draft.estimatedWeightG == Decimal(string: "24.6"))
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: draft.startedAt)
        #expect(components.year == 2026)
        #expect(components.month == 8)
        #expect(components.day == 12)
        #expect(components.hour == 14)
        #expect(components.minute == 30)
    }

    @Test("一张列表截图中的多个文件拆分为多个草稿")
    func parsesMultipleTasks() throws {
        let drafts = ScreenshotTaskParser.parse(
            lines: [
                "打印记录",
                "dragon.gcode",
                "已完成",
                "耗材 12.5g",
                "2026-08-10 09:10",
                "gear.3mf",
                "打印失败",
                "耗材 4克",
                "2026-08-11 11:00"
            ],
            fingerprint: "image-b",
            now: .now
        )

        #expect(drafts.count == 2)
        #expect(drafts[0].filename == "dragon.gcode")
        #expect(drafts[0].status == .complete)
        #expect(drafts[0].estimatedWeightG == Decimal(string: "12.5"))
        #expect(drafts[1].filename == "gear.3mf")
        #expect(drafts[1].status == .error)
        #expect(drafts[1].estimatedWeightG == 4)
    }

    @Test("相同截图重复导入不创建重复任务或重复用量")
    func importsScreenshotIdempotently() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let jobs = JobRepository(context: container.mainContext)
        let importer = ScreenshotTaskImportService(jobs: jobs)
        let draft = ScreenshotTaskDraft(
            sourceFingerprint: "same-image:0",
            filename: "cube.gcode",
            status: .complete,
            startedAt: Date(timeIntervalSince1970: 1_000),
            endedAt: Date(timeIntervalSince1970: 1_600),
            printDurationSeconds: 600,
            estimatedWeightText: "18.5",
            recognizedText: "cube.gcode\n已完成\n耗材 18.5g"
        )

        try importer.importDrafts([draft])
        try importer.importDrafts([draft])

        let imported = try #require(jobs.recentJobs().first)
        let usages = try jobs.usages(jobID: imported.id)
        #expect(try jobs.recentJobs().count == 1)
        #expect(imported.importState == .pendingConfirmation)
        #expect(imported.totalEstimatedWeightG == Decimal(string: "18.5"))
        #expect(usages.count == 1)
        #expect(usages.first?.spoolID == nil)
        #expect(usages.first?.deductionState == .pending)
    }

    @Test("不同设备导入相同截图会生成相同任务与创建操作 ID")
    func importsSameScreenshotWithDeterministicIdentity() throws {
        let firstContainer = try ModelContainerFactory.makeInMemory()
        let secondContainer = try ModelContainerFactory.makeInMemory()
        let firstJobs = JobRepository(context: firstContainer.mainContext, deviceID: UUID())
        let secondJobs = JobRepository(context: secondContainer.mainContext, deviceID: UUID())
        let draft = ScreenshotTaskDraft(
            sourceFingerprint: "same-on-two-devices:0",
            filename: "shared.gcode",
            status: .complete,
            startedAt: Date(timeIntervalSince1970: 2_000),
            endedAt: Date(timeIntervalSince1970: 2_600),
            printDurationSeconds: 600,
            estimatedWeightText: "10",
            recognizedText: "shared.gcode\n已完成"
        )

        try ScreenshotTaskImportService(jobs: firstJobs).importDrafts([draft])
        try ScreenshotTaskImportService(jobs: secondJobs).importDrafts([draft])

        let firstJob = try #require(firstJobs.recentJobs().first)
        let secondJob = try #require(secondJobs.recentJobs().first)
        let firstOperation = try #require(
            OperationRepository(context: firstContainer.mainContext).pendingOperations().first
        )
        let secondOperation = try #require(
            OperationRepository(context: secondContainer.mainContext).pendingOperations().first
        )
        #expect(firstJob.id == secondJob.id)
        #expect(firstOperation.operationID == secondOperation.operationID)
        #expect(firstOperation.entityID == firstJob.id)
        #expect(secondOperation.entityID == secondJob.id)
    }

    @Test("列表元数据位于文件名前时仍归到正确任务")
    func parsesMetadataBeforeFilename() throws {
        let drafts = ScreenshotTaskParser.parse(
            lines: [
                "打印记录",
                "已完成", "耗材 12.5g", "2026-08-10 09:10", "dragon.gcode",
                "打印失败", "耗材 4克", "2026-08-11 11:00", "gear.3mf"
            ],
            fingerprint: "metadata-first",
            now: .now
        )

        #expect(drafts.count == 2)
        #expect(drafts[0].filename == "dragon.gcode")
        #expect(drafts[0].status == .complete)
        #expect(drafts[0].estimatedWeightG == Decimal(string: "12.5"))
        #expect(drafts[1].filename == "gear.3mf")
        #expect(drafts[1].status == .error)
        #expect(drafts[1].estimatedWeightG == 4)
    }

    @Test("导入时按用户编辑后的开始时间重新计算结束时间")
    func recalculatesEndTimeAfterReviewEdit() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let jobs = JobRepository(context: container.mainContext)
        let editedStart = Date(timeIntervalSince1970: 10_000)
        let draft = ScreenshotTaskDraft(
            sourceFingerprint: "edited-time:0",
            filename: "edited.gcode",
            status: .complete,
            startedAt: editedStart,
            endedAt: Date(timeIntervalSince1970: 1_000),
            printDurationSeconds: 900,
            estimatedWeightText: "",
            recognizedText: "edited.gcode"
        )

        try ScreenshotTaskImportService(jobs: jobs).importDrafts([draft])

        #expect(try jobs.recentJobs().first?.endedAt == editedStart.addingTimeInterval(900))
    }

    @Test("截图提交默认是单色且包含一条空分配")
    func submissionDefaultsToSingleColor() {
        let submission = ScreenshotTaskSubmission(draft: taskDraft(fingerprint: "default:0"))

        #expect(submission.colorMode == .single)
        #expect(submission.allocations.count == 1)
        #expect(submission.allocations.first?.spoolID == nil)
        #expect(submission.allocations.first?.weightG == nil)
    }

    @Test("截图暂存会保存完整关联但不扣库存")
    func savesScreenshotAllocationsAsPending() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        var secondDraft = SpoolDraft.screenshotSample
        secondDraft.colorName = "黄色"
        secondDraft.colorHex = "#FFFF00"
        let secondSpool = try inventory.createSpool(secondDraft, operationID: UUID())
        let submission = ScreenshotTaskSubmission(
            draft: taskDraft(fingerprint: "pending:0"),
            colorMode: .multi,
            allocations: [
                FilamentAllocationDraft(spoolID: firstSpool.id, weightText: "9"),
                FilamentAllocationDraft(spoolID: secondSpool.id, weightText: "6.5")
            ]
        )

        try ScreenshotTaskImportService(jobs: jobs).importSubmissions(
            [submission],
            intent: .savePending
        )

        let job = try #require(jobs.recentJobs().first)
        let usages = try jobs.usages(jobID: job.id)
        #expect(job.importState == .pendingConfirmation)
        #expect(job.colorMode == .multi)
        #expect(usages.map(\.spoolID) == [firstSpool.id, secondSpool.id])
        #expect(usages.map(\.estimatedWeightG) == [9, Decimal(string: "6.5")])
        #expect(firstSpool.remainingWeightG == 1_000)
        #expect(secondSpool.remainingWeightG == 1_000)
    }

    @Test("截图核对完成后可以直接确认多卷扣减")
    func confirmsScreenshotAllocationsImmediately() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let firstSpool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let secondSpool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let submission = ScreenshotTaskSubmission(
            draft: taskDraft(fingerprint: "confirm:0"),
            colorMode: .multi,
            allocations: [
                FilamentAllocationDraft(spoolID: firstSpool.id, weightText: "14"),
                FilamentAllocationDraft(spoolID: secondSpool.id, weightText: "11")
            ]
        )
        let importer = ScreenshotTaskImportService(jobs: jobs)

        try importer.importSubmissions([submission], intent: .confirmDeduction)
        try importer.importSubmissions([submission], intent: .confirmDeduction)

        let job = try #require(jobs.recentJobs().first)
        #expect(job.importState == .confirmed)
        #expect(firstSpool.remainingWeightG == 986)
        #expect(secondSpool.remainingWeightG == 989)
        #expect(try jobs.usages(jobID: job.id).count == 2)
    }

    @Test("内容相同但提交编号不同的手动任务会分别入历史并扣减")
    func createsSeparateManualJobsForSeparateSubmissions() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let service = ManualPrintJobEntryService(jobs: jobs)
        let occurredAt = Date(timeIntervalSince1970: 30_000)
        let allocationState = FilamentAllocationEditorState(
            rows: [FilamentAllocationDraft(spoolID: spool.id, weightText: "10")]
        )

        for submissionID in [UUID(), UUID()] {
            let draft = ManualPrintJobDraft(
                submissionID: submissionID,
                filename: "repeatable-task.3mf",
                status: .complete,
                occurredAt: occurredAt,
                estimatedWeightText: "10"
            )
            try service.submit(
                draft: draft,
                allocationState: allocationState,
                intent: .confirmDeduction
            )
        }

        #expect(try jobs.recentJobs().count == 2)
        #expect(spool.remainingWeightG == 980)
        #expect(try jobs.recentJobs().allSatisfy { $0.importState == .confirmed })
    }

    @Test("同一个手动提交编号重试不会重复扣减")
    func retriesSameManualSubmissionIdempotently() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let service = ManualPrintJobEntryService(jobs: jobs)
        let draft = ManualPrintJobDraft(filename: "retry.3mf")
        let allocationState = FilamentAllocationEditorState(
            rows: [FilamentAllocationDraft(spoolID: spool.id, weightText: "12")]
        )

        try service.submit(
            draft: draft,
            allocationState: allocationState,
            intent: .confirmDeduction
        )
        try service.submit(
            draft: draft,
            allocationState: allocationState,
            intent: .confirmDeduction
        )

        #expect(try jobs.recentJobs().count == 1)
        #expect(spool.remainingWeightG == 988)
    }

    @Test("手动任务可保留已完整填写的关联且不扣库存")
    func savesManualJobAsPendingWithoutDeduction() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let service = ManualPrintJobEntryService(jobs: jobs)
        var allocationState = FilamentAllocationEditorState(mode: .multi)
        allocationState.rows[0] = FilamentAllocationDraft(spoolID: spool.id, weightText: "7.5")
        allocationState.addRow()
        allocationState.rows[1] = FilamentAllocationDraft(weightText: "未填写完整")

        let job = try service.submit(
            draft: ManualPrintJobDraft(filename: "pending.3mf", estimatedWeightText: "20"),
            allocationState: allocationState,
            intent: .savePending
        )

        let usages = try jobs.usages(jobID: job.id)
        #expect(job.importState == .pendingConfirmation)
        #expect(job.colorMode == .multi)
        #expect(usages.count == 1)
        #expect(usages.first?.spoolID == spool.id)
        #expect(usages.first?.estimatedWeightG == Decimal(string: "7.5"))
        #expect(spool.remainingWeightG == 1_000)
    }

    @Test("手动任务直接扣减失败不会留下任务或操作")
    func failedManualDeductionLeavesNoPartialTask() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        let spool = try inventory.createSpool(.screenshotSample, operationID: UUID())
        let service = ManualPrintJobEntryService(jobs: jobs)
        let draft = ManualPrintJobDraft(filename: "too-heavy.3mf")
        let allocationState = FilamentAllocationEditorState(
            rows: [FilamentAllocationDraft(spoolID: spool.id, weightText: "1001")]
        )
        let expectedJobID = StableUUID.make(
            namespace: "manual-print-job",
            value: draft.submissionID.uuidString.lowercased()
        )

        #expect(throws: JobRepositoryError.insufficientInventory) {
            try service.submit(
                draft: draft,
                allocationState: allocationState,
                intent: .confirmDeduction
            )
        }

        let operations = try OperationRepository(context: container.mainContext).pendingOperations()
        #expect(try jobs.recentJobs().isEmpty)
        #expect(try jobs.usages(jobID: expectedJobID).isEmpty)
        #expect(!operations.contains { $0.entityID == expectedJobID })
        #expect(spool.remainingWeightG == 1_000)
    }

    @Test("分配编辑状态限制单色一行和多色最多十六行")
    func allocationEditorEnforcesRowBounds() {
        var state = FilamentAllocationEditorState()
        #expect(state.mode == .single)
        #expect(state.rows.count == 1)
        #expect(state.addRow() == false)

        #expect(state.setMode(.multi) == true)
        for _ in 1..<16 {
            let didAdd = state.addRow()
            #expect(didAdd)
        }
        #expect(state.rows.count == 16)
        #expect(state.addRow() == false)

        for row in state.rows.dropFirst() { state.removeRow(id: row.id) }
        #expect(state.rows.count == 1)
        state.removeRow(id: state.rows[0].id)
        #expect(state.rows.count == 1)
    }

    @Test("切回单色前会报告需要丢弃已填写的多余行")
    func allocationEditorRequiresDiscardConfirmation() {
        var state = FilamentAllocationEditorState(mode: .multi)
        let didAdd = state.addRow()
        #expect(didAdd)
        state.rows[1].spoolID = UUID()
        state.rows[1].weightText = "5"

        #expect(state.setMode(.single) == false)
        #expect(state.mode == .multi)
        #expect(state.rows.count == 2)

        #expect(state.setMode(.single, discardingExtraRows: true) == true)
        #expect(state.mode == .single)
        #expect(state.rows.count == 1)
    }

    @Test("重复耗材卷会阻止确认且合计按各行独立计算")
    func allocationEditorDetectsDuplicatesAndComputesSubtotal() {
        let spoolID = UUID()
        var state = FilamentAllocationEditorState(
            mode: .multi,
            rows: [
                FilamentAllocationDraft(spoolID: spoolID, weightText: "3.5"),
                FilamentAllocationDraft(spoolID: spoolID, weightText: "4")
            ]
        )

        #expect(state.subtotalG == Decimal(string: "7.5"))
        #expect(state.hasDuplicateSpools)
        #expect(state.isReadyForConfirmation == false)

        state.rows[1].spoolID = UUID()
        #expect(state.hasDuplicateSpools == false)
        #expect(state.isReadyForConfirmation)
    }

    @Test("多条截图任务共用同一卷耗材且累计超出剩余量时全部拒绝且不扣料")
    func rejectsBatchScreenshotConfirmationWhenCombinedWeightExceedsSpool() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        var spoolDraft = SpoolDraft.screenshotSample
        spoolDraft.remainingWeightG = 100
        let spool = try inventory.createSpool(spoolDraft, operationID: UUID())
        let first = ScreenshotTaskSubmission(
            draft: taskDraft(fingerprint: "batch-1:0"),
            colorMode: .single,
            allocations: [FilamentAllocationDraft(spoolID: spool.id, weightText: "60")]
        )
        let second = ScreenshotTaskSubmission(
            draft: taskDraft(fingerprint: "batch-2:0"),
            colorMode: .single,
            allocations: [FilamentAllocationDraft(spoolID: spool.id, weightText: "60")]
        )
        let importer = ScreenshotTaskImportService(jobs: jobs)

        #expect(throws: JobRepositoryError.insufficientInventory) {
            try importer.importSubmissions([first, second], intent: .confirmDeduction)
        }

        #expect(try jobs.recentJobs().isEmpty)
        #expect(spool.remainingWeightG == 100)
    }

    @Test("K2 历史同步导入已完结任务、跳过打印中任务且不覆盖已忽略记录")
    func syncsK2HistoryIdempotentlyAndRespectsIgnoredJobs() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        var spoolDraft = SpoolDraft.screenshotSample
        spoolDraft.remainingWeightG = 500
        let spool = try inventory.createSpool(spoolDraft, operationID: UUID())
        let syncService = K2JobSyncService(jobs: jobs)
        let remoteJobs = [
            MoonrakerHistoryJobDTO(
                jobID: "00007D",
                filename: "结构07.stl_PLA_40m48s.gcode",
                status: "completed",
                startTime: 1_795_620_592.69,
                endTime: 1_795_623_225.04,
                printDuration: 2_589.92,
                filamentUsedMM: 3_250.34
            ),
            MoonrakerHistoryJobDTO(
                jobID: "00007C",
                filename: "爪子.stl_PLA_15m2s.gcode",
                status: "completed",
                startTime: 1_795_589_016.95,
                endTime: 1_795_590_131.63,
                printDuration: 1_069.46,
                filamentUsedMM: 645.22
            ),
            MoonrakerHistoryJobDTO(
                jobID: "00007E",
                filename: "printing.gcode",
                status: "in_progress",
                startTime: 1_795_624_000.0,
                endTime: nil,
                printDuration: 30,
                filamentUsedMM: 120
            )
        ]

        let firstSummary = try syncService.importRemoteJobs(remoteJobs, hostname: "K2-9859")
        #expect(firstSummary.importedCount == 2)
        #expect(firstSummary.skippedActiveCount == 1)
        let pending = try jobs.pendingJobs()
        #expect(pending.count == 2)
        #expect(pending.first?.totalEstimatedWeightG == Decimal(string: "9.7"))

        // 忽略第一条任务并验证再次同步不会将其重新拉回待确认
        try jobs.ignorePendingJob(jobID: pending[0].id)
        let secondSummary = try syncService.importRemoteJobs(remoteJobs, hostname: "K2-9859")
        #expect(secondSummary.importedCount == 0)
        #expect(secondSummary.skippedExistingCount == 2)
        #expect(try jobs.pendingJobs().count == 1)

        // 批量忽略剩余待确认任务不会扣减库存
        let ignoredCount = try jobs.ignoreAllPendingJobs()
        #expect(ignoredCount == 1)
        #expect(try jobs.pendingJobs().isEmpty)
        #expect(spool.remainingWeightG == 500)
    }

    @Test("已忽略的 K2 任务恢复到待确认后可以重新完成耗材扣减")
    func reopensIgnoredK2JobAndConfirmsDeduction() throws {
        let container = try ModelContainerFactory.makeInMemory()
        let inventory = InventoryRepository(context: container.mainContext)
        let jobs = JobRepository(context: container.mainContext)
        var spoolDraft = SpoolDraft.screenshotSample
        spoolDraft.remainingWeightG = 500
        let spool = try inventory.createSpool(spoolDraft, operationID: UUID())
        let syncService = K2JobSyncService(jobs: jobs)
        let remoteJob = MoonrakerHistoryJobDTO(
            jobID: "00009A",
            filename: "bracket.gcode",
            status: "completed",
            startTime: 1_795_620_000.0,
            endTime: 1_795_621_000.0,
            printDuration: 1_000,
            filamentUsedMM: 2_000
        )

        _ = try syncService.importRemoteJobs([remoteJob], hostname: "K2-9859")
        let pendingJob = try #require(jobs.pendingJobs().first)
        try jobs.ignorePendingJob(jobID: pendingJob.id)
        #expect(try jobs.pendingJobs().isEmpty)
        #expect(pendingJob.importState == .confirmed)

        try jobs.revertConfirmedJob(jobID: pendingJob.id)
        #expect(pendingJob.importState == .pendingConfirmation)
        #expect(try jobs.pendingJobs().count == 1)

        try jobs.confirmAllocations(
            jobID: pendingJob.id,
            mode: .single,
            allocations: [FilamentAllocation(slotIndex: 0, spoolID: spool.id, weightG: 6)]
        )
        #expect(pendingJob.importState == .confirmed)
        #expect(spool.remainingWeightG == 494)
    }

    @Test("手动任务、截图草稿、单卷用量与 OCR 解析均正确处理千位分隔符并拒绝非法后缀")
    func parsesGroupedWeightsAndDurationsAcrossJobDraftsAndOCR() throws {
        // ManualPrintJobDraft
        #expect(ManualPrintJobDraft(filename: "a", estimatedWeightText: "1,000").estimatedWeightG == 1_000)
        #expect(ManualPrintJobDraft(filename: "a", estimatedWeightText: "1,234.5").estimatedWeightG == Decimal(string: "1234.5"))
        #expect(ManualPrintJobDraft(filename: "a", estimatedWeightText: "1 000").estimatedWeightG == 1_000)
        #expect(ManualPrintJobDraft(filename: "a", estimatedWeightText: "100g").estimatedWeightG == nil)
        #expect(!ManualPrintJobDraft(filename: "a", estimatedWeightText: "100g").hasValidEstimatedWeight)
        #expect(ManualPrintJobDraft(filename: "a", estimatedWeightText: "1.2.3").estimatedWeightG == nil)

        // ScreenshotTaskDraft
        #expect(taskDraft(fingerprint: "w1", weightText: "1,000").estimatedWeightG == 1_000)
        #expect(taskDraft(fingerprint: "w2", weightText: "1,234.5").estimatedWeightG == Decimal(string: "1234.5"))
        #expect(taskDraft(fingerprint: "w3", weightText: "1 000").estimatedWeightG == 1_000)
        #expect(taskDraft(fingerprint: "w4", weightText: "100g").estimatedWeightG == nil)

        // FilamentAllocationDraft
        let spoolID = UUID()
        #expect(FilamentAllocationDraft(spoolID: spoolID, weightText: "1,000").weightG == 1_000)
        #expect(FilamentAllocationDraft(spoolID: spoolID, weightText: "1,234.5").weightG == Decimal(string: "1234.5"))
        #expect(FilamentAllocationDraft(spoolID: spoolID, weightText: "1 000").weightG == 1_000)
        #expect(FilamentAllocationDraft(spoolID: spoolID, weightText: "100g").weightG == nil)

        // ScreenshotTaskParser OCR（重量与时长千位分组）
        let fixedNow = Date(timeIntervalSince1970: 1_786_521_600)
        let cases: [(line: String, expectedWeight: String)] = [
            ("耗材用量：1,000 g", "1000"),
            ("耗材用量：1,234.5 g", "1234.5"),
            ("耗材用量：1,000,000 g", "1000000"),
            ("耗材用量：1.234,5 g", "1234.5")
        ]
        for (index, item) in cases.enumerated() {
            let parsed = ScreenshotTaskParser.parse(
                lines: ["part_\(index).gcode", "已完成", item.line],
                fingerprint: "ocr-weight-\(index)",
                now: fixedNow
            )
            let draft = try #require(parsed.first)
            #expect(draft.estimatedWeightText == item.expectedWeight)
            #expect(draft.estimatedWeightG == Decimal(string: item.expectedWeight))
        }

        let durationParsed = ScreenshotTaskParser.parse(
            lines: ["long_job.gcode", "已完成", "打印时长：1,000 分钟", "耗材用量：50 g"],
            fingerprint: "ocr-duration-1000",
            now: fixedNow
        )
        let durationDraft = try #require(durationParsed.first)
        #expect(durationDraft.printDurationSeconds == 60_000)
    }

#if os(iOS)
    @Test("Vision 在设备本地识别清晰的任务截图文字")
    func recognizesRenderedTaskScreenshot() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1_200, height: 800))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1_200, height: 800))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .semibold),
                .foregroundColor: UIColor.black
            ]
            NSString(string: "dragon.gcode\nCompleted\nFilament 24.6 g").draw(
                in: CGRect(x: 70, y: 80, width: 1_060, height: 640),
                withAttributes: attributes
            )
        }
        let data = try #require(image.pngData())

        let recognized = try await ScreenshotTextRecognizer.recognize(data: data)
            .joined(separator: " ")
            .lowercased()

        #expect(recognized.contains("dragon.gcode"))
        #expect(recognized.contains("24.6"))
    }
#endif

    private func taskDraft(fingerprint: String, weightText: String = "100") -> ScreenshotTaskDraft {
        ScreenshotTaskDraft(
            sourceFingerprint: fingerprint,
            filename: "multi-color.gcode",
            status: .complete,
            startedAt: Date(timeIntervalSince1970: 20_000),
            endedAt: Date(timeIntervalSince1970: 20_600),
            printDurationSeconds: 600,
            estimatedWeightText: weightText,
            recognizedText: "multi-color.gcode\n耗材 100g"
        )
    }
}

private extension SpoolDraft {
    static let screenshotSample = SpoolDraft(
        brand: "Test",
        productLine: "PLA",
        materialType: .pla,
        colorName: "白色",
        colorHex: "#FFFFFF",
        diameterMM: 1.75,
        densityGPerCM3: 1.24,
        nominalNetWeightG: 1_000,
        remainingWeightG: 1_000,
        emptySpoolWeightG: nil,
        lotNumber: "",
        notes: ""
    )
}
