import Foundation
import SwiftData

@MainActor
final class JobRepository {
    private let context: ModelContext
    private let operations: OperationRepository

    init(context: ModelContext, deviceID: UUID = DeviceIdentity.current) {
        self.context = context
        operations = OperationRepository(context: context, deviceID: deviceID)
    }

    func recentJobs() throws -> [PrintJobModel] {
        try context.fetch(FetchDescriptor<PrintJobModel>())
            .filter { $0.deletedAt == nil }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func pendingJobs() throws -> [PrintJobModel] {
        try recentJobs().filter { $0.importState == .pendingConfirmation }
    }

    func job(externalKey: String) throws -> PrintJobModel? {
        try context.fetch(FetchDescriptor<PrintJobModel>())
            .first { $0.externalJobKey == externalKey }
    }

    @discardableResult
    func upsertJob(_ draft: PrintJobDraft, operationID: UUID) throws -> PrintJobModel {
        if let existing = try job(externalKey: draft.externalJobKey) {
            guard try operations.operation(id: operationID) == nil else { return existing }
            let baseVersion = existing.version
            existing.status = draft.status
            existing.endedAt = draft.endedAt
            existing.printDurationSeconds = draft.printDurationSeconds
            existing.totalFilamentLengthMM = draft.totalFilamentLengthMM.map {
                NSDecimalNumber(decimal: $0).doubleValue
            }
            existing.totalEstimatedWeightMG = try draft.totalEstimatedWeightG.map {
                try WeightStorage.milligrams(from: $0)
            }
            existing.importState = draft.importState
            existing.updatedAt = .now
            existing.version += 1
            record(kind: .edit, entityID: existing.id, version: baseVersion, operationID: operationID)
            try context.save()
            return existing
        }
        let job = try PrintJobModel(draft: draft)
        context.insert(job)
        record(kind: .create, entityID: job.id, version: 0, operationID: operationID)
        try context.save()
        return job
    }

    func addUsage(
        jobID: UUID,
        slotIndex: Int,
        spoolID: UUID?,
        estimatedWeightG: Decimal?,
        state: DeductionState
    ) throws {
        if let existing = try usages(jobID: jobID).first(where: { $0.slotIndex == slotIndex }) {
            existing.spoolID = spoolID
            existing.estimatedWeightMG = try estimatedWeightG.map {
                try WeightStorage.milligrams(from: $0)
            }
            existing.deductionState = state
            existing.updatedAt = .now
            existing.version += 1
            try context.save()
            return
        }
        context.insert(
            try JobFilamentUsageModel(
                jobID: jobID,
                slotIndex: slotIndex,
                spoolID: spoolID,
                estimatedWeightG: estimatedWeightG,
                state: state
            )
        )
        try context.save()
    }

    func usages(jobID: UUID) throws -> [JobFilamentUsageModel] {
        try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
            .filter { $0.jobID == jobID && $0.deletedAt == nil }
            .sorted { $0.slotIndex < $1.slotIndex }
    }

    func markConfirmed(jobID: UUID, operationID: UUID = UUID()) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let job = try recentJobs().first(where: { $0.id == jobID }) else { return }
        let baseVersion = job.version
        job.importState = .confirmed
        job.version += 1
        job.updatedAt = .now
        record(kind: .edit, entityID: job.id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    private func record(
        kind: InventoryOperationKind,
        entityID: UUID,
        version: Int64,
        operationID: UUID
    ) {
        context.insert(
            InventoryOperationModel(
                operationID: operationID,
                deviceID: operations.deviceID,
                kind: kind,
                entityID: entityID,
                baseVersion: version
            )
        )
    }
}
