import Foundation
import Observation

@MainActor
@Observable
final class JobsViewModel {
    private let jobsRepository: JobRepository
    private let inventory: InventoryRepository

    var jobs: [PrintJobModel] = []
    var spools: [FilamentSpoolModel] = []
    var errorMessage: String?

    init(jobs: JobRepository, inventory: InventoryRepository) {
        jobsRepository = jobs
        self.inventory = inventory
        refresh()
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
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func confirm(jobID: UUID, spoolID: UUID, actualWeightG: Decimal) throws {
        try inventory.deduct(
            id: spoolID,
            weightG: actualWeightG,
            operationID: UUID()
        )
        try jobsRepository.addUsage(
            jobID: jobID,
            slotIndex: -1,
            spoolID: spoolID,
            estimatedWeightG: actualWeightG,
            state: .applied
        )
        try jobsRepository.markConfirmed(jobID: jobID)
        refresh()
    }
}
