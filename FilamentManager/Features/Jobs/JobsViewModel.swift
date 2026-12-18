import Foundation
import Observation

@MainActor
@Observable
final class JobsViewModel {
    private let jobsRepository: JobRepository
    private let inventory: InventoryRepository
    private let slotsService: CFSSlotService?
    private let printerController: PrinterConnectionController?

    var jobs: [PrintJobModel] = []
    var spools: [FilamentSpoolModel] = []
    private(set) var spoolsByID: [UUID: FilamentSpoolModel] = [:]
    var usagesByJobID: [UUID: [JobFilamentUsageModel]] = [:]
    private(set) var slotNamesBySpoolID: [UUID: String] = [:]
    var isSyncingK2Jobs = false
    var lastSyncSummary: String?
    var errorMessage: String?

    init(
        jobs: JobRepository,
        inventory: InventoryRepository,
        slots: CFSSlotService? = nil,
        printerController: PrinterConnectionController? = nil
    ) {
        jobsRepository = jobs
        self.inventory = inventory
        slotsService = slots
        self.printerController = printerController
    }

    var pendingJobs: [PrintJobModel] {
        jobs.filter { $0.importState == .pendingConfirmation }
    }

    var currentJob: PrintJobModel? {
        jobs.first { $0.status == .printing }
    }

    var recentJobs: [PrintJobModel] {
        jobs.filter { $0.status != .printing && $0.importState != .pendingConfirmation }
    }

    func refresh() {
        do {
            jobs = try jobsRepository.recentJobs()
            var slotMap: [UUID: String] = [:]
            if let slotsService {
                for assignment in try slotsService.assignments() {
                    if let spoolID = assignment.spoolID {
                        slotMap[spoolID] = "A\(assignment.slotIndex + 1)"
                    }
                }
            }
            slotNamesBySpoolID = slotMap

            let allSpools = try inventory.allSpools()
            spoolsByID = Dictionary(uniqueKeysWithValues: allSpools.map { ($0.id, $0) })
            let activeSpools = try inventory.activeSpools().filter { $0.status != .empty }
            spools = activeSpools.sorted { lhs, rhs in
                switch (slotMap[lhs.id], slotMap[rhs.id]) {
                case let (left?, right?):
                    return left < right
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    return lhs.updatedAt > rhs.updatedAt
                }
            }
            usagesByJobID = try jobsRepository.normalizedUsagesByJobID()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func confirm(jobID: UUID, spoolID: UUID, actualWeightG: Decimal) throws {
        try jobsRepository.confirmUsage(
            jobID: jobID,
            spoolID: spoolID,
            actualWeightG: actualWeightG
        )
        refresh()
    }

    func allocationState(for job: PrintJobModel) -> FilamentAllocationEditorState {
        let rows = usages(for: job.id).compactMap { usage -> FilamentAllocationDraft? in
            guard let spoolID = usage.spoolID else { return nil }
            let weight = usage.confirmedWeightG ?? usage.estimatedWeightG
            return FilamentAllocationDraft(
                id: usage.id,
                spoolID: spoolID,
                weightText: weight.map(DecimalFormatting.plainString) ?? ""
            )
        }
        let defaultRows: [FilamentAllocationDraft]
        if rows.isEmpty {
            if job.colorMode == .single, let estimated = job.totalEstimatedWeightG, estimated > 0 {
                defaultRows = [FilamentAllocationDraft(weightText: DecimalFormatting.plainString(estimated))]
            } else {
                defaultRows = [FilamentAllocationDraft()]
            }
        } else {
            defaultRows = rows
        }
        return FilamentAllocationEditorState(
            mode: job.colorMode,
            rows: defaultRows
        )
    }

    func usages(for jobID: UUID) -> [JobFilamentUsageModel] {
        usagesByJobID[jobID] ?? []
    }

    func savePending(jobID: UUID, state: FilamentAllocationEditorState) throws {
        try jobsRepository.savePendingAllocations(
            jobID: jobID,
            mode: state.mode,
            allocations: state.completeAllocations
        )
        refresh()
    }

    func confirm(jobID: UUID, state: FilamentAllocationEditorState) throws {
        try jobsRepository.confirmAllocations(
            jobID: jobID,
            mode: state.mode,
            allocations: state.completeAllocations
        )
        refresh()
    }

    func ignorePending(jobID: UUID) throws {
        try jobsRepository.ignorePendingJob(jobID: jobID)
        refresh()
    }

    func revertConfirmed(jobID: UUID) throws {
        try jobsRepository.revertConfirmedJob(jobID: jobID)
        refresh()
    }

    @discardableResult
    func ignoreAllPending() throws -> Int {
        let count = try jobsRepository.ignoreAllPendingJobs()
        if count > 0 {
            lastSyncSummary = "已忽略 \(count) 条待确认任务（未扣减库存）"
        }
        refresh()
        return count
    }

    @discardableResult
    func syncFromK2(limit: Int = 20) async -> Bool {
        guard !isSyncingK2Jobs else { return false }
        guard let printerController else {
            errorMessage = "未配置打印机连接"
            return false
        }
        isSyncingK2Jobs = true
        defer { isSyncingK2Jobs = false }
        do {
            let result = try await printerController.ensureConnectedAndFetchHistory(limit: limit)
            let summary = try K2JobSyncService(jobs: jobsRepository).importRemoteJobs(
                result.jobs,
                hostname: result.hostname
            )
            refresh()
            lastSyncSummary = summary.message
            errorMessage = nil
            return true
        } catch {
            if AsyncCancellation.isCancellation(error) {
                return false
            }
            errorMessage = error.localizedDescription
            return false
        }
    }
}
