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

    private func taskDraft(fingerprint: String) -> ScreenshotTaskDraft {
        ScreenshotTaskDraft(
            sourceFingerprint: fingerprint,
            filename: "multi-color.gcode",
            status: .complete,
            startedAt: Date(timeIntervalSince1970: 20_000),
            endedAt: Date(timeIntervalSince1970: 20_600),
            printDurationSeconds: 600,
            estimatedWeightText: "100",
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
