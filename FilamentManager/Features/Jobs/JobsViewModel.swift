import Foundation
import Observation

@MainActor
@Observable
final class JobsViewModel {
    private let jobsRepository: JobRepository
    private let inventory: InventoryRepository

    var jobs: [PrintJobModel] = []
    var spools: [FilamentSpoolModel] = []
    var usagesByJobID: [UUID: [JobFilamentUsageModel]] = [:]
    var errorMessage: String?

    init(jobs: JobRepository, inventory: InventoryRepository) {
        jobsRepository = jobs
        self.inventory = inventory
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
            spools = try inventory.activeSpools().filter { $0.status != .empty }
            usagesByJobID = try Dictionary(uniqueKeysWithValues: jobs.map { job in
                (job.id, try jobsRepository.normalizedUsages(jobID: job.id))
            })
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
                weightText: weight.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            )
        }
        return FilamentAllocationEditorState(
            mode: job.colorMode,
            rows: rows.isEmpty ? [FilamentAllocationDraft()] : rows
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
}
