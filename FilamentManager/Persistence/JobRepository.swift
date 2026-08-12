import Foundation
import SwiftData

enum JobRepositoryError: Error, LocalizedError, Equatable {
    case jobNotFound
    case spoolNotFound
    case invalidWeight
    case insufficientInventory

    var errorDescription: String? {
        switch self {
        case .jobNotFound: "找不到待确认任务。"
        case .spoolNotFound: "找不到所选耗材卷。"
        case .invalidWeight: "请输入有效的非负耗材用量。"
        case .insufficientInventory: "该耗材卷的剩余量不足。"
        }
    }
}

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
    func upsertJob(
        _ draft: PrintJobDraft,
        id: UUID? = nil,
        operationID: UUID
    ) throws -> PrintJobModel {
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
            existing.colorMode = draft.colorMode
            existing.updatedAt = .now
            existing.version += 1
            record(kind: .edit, entityID: existing.id, version: baseVersion, operationID: operationID)
            try context.save()
            return existing
        }
        let job = try PrintJobModel(id: id ?? UUID(), draft: draft)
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

    func normalizedUsages(jobID: UUID) throws -> [JobFilamentUsageModel] {
        let current = try usages(jobID: jobID)
        guard !current.contains(where: { $0.slotIndex == 0 }),
              let legacy = current.first(where: { $0.slotIndex == -1 })
        else { return current.filter { $0.slotIndex >= 0 } }
        return [legacy] + current.filter { $0.slotIndex > 0 }
    }

    func savePendingAllocations(
        jobID: UUID,
        mode: PrintColorMode,
        allocations: [FilamentAllocation]
    ) throws {
        if !allocations.isEmpty {
            try FilamentAllocationValidator.validate(mode: mode, allocations: allocations)
        }
        guard let job = try recentJobs().first(where: { $0.id == jobID }) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }

        let timestamp = Date.now
        let allUsages = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
            .filter { $0.jobID == jobID }
        let retainedSlots = Set(allocations.map(\.slotIndex))

        try context.transaction {
            for usage in allUsages where usage.deletedAt == nil && !retainedSlots.contains(usage.slotIndex) {
                usage.deletedAt = timestamp
                usage.updatedAt = timestamp
                usage.version += 1
            }

            for allocation in allocations {
                let usageID = Self.usageID(jobID: jobID, slotIndex: allocation.slotIndex)
                let storedWeight = try WeightStorage.milligrams(from: allocation.weightG)
                if let usage = allUsages.first(where: { $0.id == usageID }) {
                    usage.slotIndex = allocation.slotIndex
                    usage.spoolID = allocation.spoolID
                    usage.estimatedWeightMG = storedWeight
                    usage.confirmedWeightMG = nil
                    usage.deductionState = .pending
                    usage.deletedAt = nil
                    usage.updatedAt = timestamp
                    usage.version += 1
                } else {
                    context.insert(
                        try JobFilamentUsageModel(
                            id: usageID,
                            jobID: jobID,
                            slotIndex: allocation.slotIndex,
                            spoolID: allocation.spoolID,
                            estimatedWeightG: allocation.weightG,
                            state: .pending
                        )
                    )
                }
            }

            job.colorMode = mode
            job.importState = .pendingConfirmation
            job.updatedAt = timestamp
            job.version += 1
        }
    }

    func confirmUsage(
        jobID: UUID,
        spoolID: UUID,
        actualWeightG: Decimal,
        beforeCommit: () throws -> Void = {}
    ) throws {
        let deductionOperationID = StableUUID.make(
            namespace: "confirmed-print-deduction",
            value: jobID.uuidString.lowercased()
        )
        let jobOperationID = StableUUID.make(
            namespace: "confirmed-print-job",
            value: jobID.uuidString.lowercased()
        )
        if try operations.operation(id: deductionOperationID) != nil,
           try operations.operation(id: jobOperationID) != nil {
            return
        }
        guard let job = try recentJobs().first(where: { $0.id == jobID }) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }
        guard actualWeightG >= 0 else { throw JobRepositoryError.invalidWeight }
        guard let spool = try context.fetch(FetchDescriptor<FilamentSpoolModel>()).first(where: {
            $0.id == spoolID && $0.deletedAt == nil && $0.status != .archived
        }) else {
            throw JobRepositoryError.spoolNotFound
        }
        let remaining = spool.remainingWeightG - actualWeightG
        guard remaining >= 0 else { throw JobRepositoryError.insufficientInventory }

        let storedWeight = try WeightStorage.milligrams(from: actualWeightG)
        let existingUsage = try usages(jobID: job.id).first(where: { $0.slotIndex == -1 })
        let spoolBaseVersion = spool.version
        let jobBaseVersion = job.version
        let spoolOriginalRemaining = spool.remainingWeightMG
        let spoolOriginalStatus = spool.statusRaw
        let spoolOriginalUpdatedAt = spool.updatedAt
        let jobOriginalState = job.importStateRaw
        let jobOriginalUpdatedAt = job.updatedAt
        let usageOriginal = existingUsage.map {
            (
                spoolID: $0.spoolID,
                estimatedWeightMG: $0.estimatedWeightMG,
                confirmedWeightMG: $0.confirmedWeightMG,
                deductionStateRaw: $0.deductionStateRaw,
                updatedAt: $0.updatedAt,
                version: $0.version
            )
        }
        let timestamp = Date.now

        do {
            try context.transaction {
                spool.remainingWeightMG = try WeightStorage.milligrams(from: remaining)
                spool.status = remaining == 0 ? .empty : .inUse
                spool.version += 1
                spool.updatedAt = timestamp

                if let existingUsage {
                    existingUsage.spoolID = spoolID
                    existingUsage.estimatedWeightMG = storedWeight
                    existingUsage.confirmedWeightMG = storedWeight
                    existingUsage.deductionState = .applied
                    existingUsage.updatedAt = timestamp
                    existingUsage.version += 1
                } else {
                    let usage = try JobFilamentUsageModel(
                        jobID: job.id,
                        slotIndex: -1,
                        spoolID: spoolID,
                        estimatedWeightG: actualWeightG,
                        state: .applied
                    )
                    usage.confirmedWeightMG = storedWeight
                    context.insert(usage)
                }

                job.importState = .confirmed
                job.version += 1
                job.updatedAt = timestamp
                record(
                    kind: .printDeduction,
                    entityID: spool.id,
                    version: spoolBaseVersion,
                    operationID: deductionOperationID
                )
                record(
                    kind: .edit,
                    entityID: job.id,
                    version: jobBaseVersion,
                    operationID: jobOperationID
                )
                try beforeCommit()
            }
        } catch {
            context.rollback()
            // SwiftData 回滚持久化事务后，已注册实例仍可能保留修改后的内存值；
            // 显式恢复可避免界面在失败后显示一次并未落盘的扣减。
            spool.remainingWeightMG = spoolOriginalRemaining
            spool.statusRaw = spoolOriginalStatus
            spool.version = spoolBaseVersion
            spool.updatedAt = spoolOriginalUpdatedAt
            job.importStateRaw = jobOriginalState
            job.version = jobBaseVersion
            job.updatedAt = jobOriginalUpdatedAt
            if let existingUsage, let usageOriginal {
                existingUsage.spoolID = usageOriginal.spoolID
                existingUsage.estimatedWeightMG = usageOriginal.estimatedWeightMG
                existingUsage.confirmedWeightMG = usageOriginal.confirmedWeightMG
                existingUsage.deductionStateRaw = usageOriginal.deductionStateRaw
                existingUsage.updatedAt = usageOriginal.updatedAt
                existingUsage.version = usageOriginal.version
            }
            throw error
        }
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

    private static func usageID(jobID: UUID, slotIndex: Int) -> UUID {
        StableUUID.make(
            namespace: "job-filament-usage",
            value: "\(jobID.uuidString.lowercased()):\(slotIndex)"
        )
    }
}
