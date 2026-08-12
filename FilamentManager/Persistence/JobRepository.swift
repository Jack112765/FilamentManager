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
        case .invalidWeight: "请输入大于 0 克的耗材用量。"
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

    func removeUnconfirmedManualJob(jobID: UUID) throws {
        let allJobs = try context.fetch(FetchDescriptor<PrintJobModel>())
        guard let job = allJobs.first(where: { $0.id == jobID }),
              job.importState == .pendingConfirmation,
              job.externalJobKey.hasPrefix("manual:")
        else { return }

        let allUsages = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
        let jobUsages = allUsages.filter { $0.jobID == jobID }
        let relatedEntityIDs = Set([jobID] + jobUsages.map(\.id))
        let relatedOperations = try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .filter { relatedEntityIDs.contains($0.entityID) }

        try context.transaction {
            for operation in relatedOperations { context.delete(operation) }
            for usage in jobUsages { context.delete(usage) }
            context.delete(job)
        }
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
                let baseVersion = usage.version
                usage.deletedAt = timestamp
                usage.updatedAt = timestamp
                usage.version += 1
                record(
                    kind: .edit,
                    entityID: usage.id,
                    version: baseVersion,
                    operationID: Self.usageMutationOperationID(
                        jobID: jobID,
                        slotIndex: usage.slotIndex,
                        value: "deleted"
                    )
                )
            }

            for allocation in allocations {
                let usageID = Self.usageID(jobID: jobID, slotIndex: allocation.slotIndex)
                let storedWeight = try WeightStorage.milligrams(from: allocation.weightG)
                if let usage = allUsages.first(where: { $0.id == usageID }) {
                    guard usage.spoolID != allocation.spoolID
                            || usage.estimatedWeightMG != storedWeight
                            || usage.confirmedWeightMG != nil
                            || usage.deductionState != .pending
                            || usage.deletedAt != nil
                    else { continue }
                    let baseVersion = usage.version
                    usage.slotIndex = allocation.slotIndex
                    usage.spoolID = allocation.spoolID
                    usage.estimatedWeightMG = storedWeight
                    usage.confirmedWeightMG = nil
                    usage.deductionState = .pending
                    usage.deletedAt = nil
                    usage.updatedAt = timestamp
                    usage.version += 1
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: baseVersion,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: allocation.slotIndex,
                            value: "pending:\(allocation.spoolID.uuidString.lowercased()):\(storedWeight)"
                        )
                    )
                } else {
                    let usage = try JobFilamentUsageModel(
                        id: usageID,
                        jobID: jobID,
                        slotIndex: allocation.slotIndex,
                        spoolID: allocation.spoolID,
                        estimatedWeightG: allocation.weightG,
                        state: .pending
                    )
                    context.insert(usage)
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: 0,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: allocation.slotIndex,
                            value: "pending:\(allocation.spoolID.uuidString.lowercased()):\(storedWeight)"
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
        try confirmAllocations(
            jobID: jobID,
            mode: .single,
            allocations: [
                FilamentAllocation(slotIndex: 0, spoolID: spoolID, weightG: actualWeightG)
            ],
            beforeCommit: beforeCommit
        )
    }

    func confirmAllocations(
        jobID: UUID,
        mode: PrintColorMode,
        allocations: [FilamentAllocation],
        beforeCommit: () throws -> Void = {}
    ) throws {
        try FilamentAllocationValidator.validate(mode: mode, allocations: allocations)
        let jobOperationID = StableUUID.make(
            namespace: "confirmed-print-job",
            value: jobID.uuidString.lowercased()
        )
        if try operations.operation(id: jobOperationID) != nil { return }
        guard let job = try recentJobs().first(where: { $0.id == jobID }) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }

        let activeSpools = try context.fetch(FetchDescriptor<FilamentSpoolModel>()).filter {
            $0.deletedAt == nil && $0.status != .archived
        }
        let spoolsByID = Dictionary(uniqueKeysWithValues: activeSpools.map { ($0.id, $0) })
        let selected = try allocations.map { allocation -> (FilamentAllocation, FilamentSpoolModel) in
            guard let spool = spoolsByID[allocation.spoolID] else {
                throw JobRepositoryError.spoolNotFound
            }
            guard spool.remainingWeightG >= allocation.weightG else {
                throw JobRepositoryError.insufficientInventory
            }
            return (allocation, spool)
        }

        let allUsages = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
            .filter { $0.jobID == jobID }
        var existingBySlot: [Int: JobFilamentUsageModel] = [:]
        for allocation in allocations {
            let stableID = Self.usageID(jobID: jobID, slotIndex: allocation.slotIndex)
            if let stable = allUsages.first(where: { $0.id == stableID }) {
                existingBySlot[allocation.slotIndex] = stable
            } else if allocation.slotIndex == 0,
                      let legacy = allUsages.first(where: { $0.slotIndex == -1 && $0.deletedAt == nil }) {
                existingBySlot[allocation.slotIndex] = legacy
            }
        }

        let spoolSnapshots = selected.map { _, spool in SpoolStateSnapshot(spool) }
        let usageSnapshots = allUsages.map(UsageStateSnapshot.init)
        let jobBaseVersion = job.version
        let jobOriginalState = job.importStateRaw
        let jobOriginalColorMode = job.colorModeRaw
        let jobOriginalUpdatedAt = job.updatedAt
        let timestamp = Date.now

        do {
            try context.transaction {
                let retainedUsageIDs = Set(existingBySlot.values.map(\.id))
                for usage in allUsages where usage.deletedAt == nil && !retainedUsageIDs.contains(usage.id) {
                    usage.deletedAt = timestamp
                    usage.updatedAt = timestamp
                    usage.version += 1
                }

                for (allocation, spool) in selected {
                    let remaining = spool.remainingWeightG - allocation.weightG
                    let spoolBaseVersion = spool.version
                    spool.remainingWeightMG = try WeightStorage.milligrams(from: remaining)
                    spool.status = remaining == 0 ? .empty : .inUse
                    spool.version += 1
                    spool.updatedAt = timestamp

                    let storedWeight = try WeightStorage.milligrams(from: allocation.weightG)
                    if let usage = existingBySlot[allocation.slotIndex] {
                        let usageBaseVersion = usage.version
                        usage.spoolID = allocation.spoolID
                        usage.estimatedWeightMG = storedWeight
                        usage.confirmedWeightMG = storedWeight
                        usage.deductionState = .applied
                        usage.deletedAt = nil
                        usage.updatedAt = timestamp
                        usage.version += 1
                        record(
                            kind: .edit,
                            entityID: usage.id,
                            version: usageBaseVersion,
                            operationID: Self.usageMutationOperationID(
                                jobID: jobID,
                                slotIndex: allocation.slotIndex,
                                value: "applied:\(allocation.spoolID.uuidString.lowercased()):\(storedWeight)"
                            )
                        )
                    } else {
                        let usage = try JobFilamentUsageModel(
                            id: Self.usageID(jobID: jobID, slotIndex: allocation.slotIndex),
                            jobID: job.id,
                            slotIndex: allocation.slotIndex,
                            spoolID: allocation.spoolID,
                            estimatedWeightG: allocation.weightG,
                            state: .applied
                        )
                        usage.confirmedWeightMG = storedWeight
                        context.insert(usage)
                        record(
                            kind: .edit,
                            entityID: usage.id,
                            version: 0,
                            operationID: Self.usageMutationOperationID(
                                jobID: jobID,
                                slotIndex: allocation.slotIndex,
                                value: "applied:\(allocation.spoolID.uuidString.lowercased()):\(storedWeight)"
                            )
                        )
                    }

                    record(
                        kind: .printDeduction,
                        entityID: spool.id,
                        version: spoolBaseVersion,
                        operationID: Self.deductionOperationID(
                            jobID: jobID,
                            slotIndex: allocation.slotIndex
                        )
                    )
                }

                job.colorMode = mode
                job.importState = .confirmed
                job.version += 1
                job.updatedAt = timestamp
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
            for snapshot in spoolSnapshots { snapshot.restore() }
            for snapshot in usageSnapshots { snapshot.restore() }
            job.importStateRaw = jobOriginalState
            job.colorModeRaw = jobOriginalColorMode
            job.version = jobBaseVersion
            job.updatedAt = jobOriginalUpdatedAt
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

    private static func deductionOperationID(jobID: UUID, slotIndex: Int) -> UUID {
        StableUUID.make(
            namespace: "confirmed-print-deduction",
            value: "\(jobID.uuidString.lowercased()):\(slotIndex)"
        )
    }

    private static func usageMutationOperationID(
        jobID: UUID,
        slotIndex: Int,
        value: String
    ) -> UUID {
        StableUUID.make(
            namespace: "job-filament-usage-mutation",
            value: "\(jobID.uuidString.lowercased()):\(slotIndex):\(value)"
        )
    }
}

private struct SpoolStateSnapshot {
    let model: FilamentSpoolModel
    let remainingWeightMG: Int64
    let statusRaw: String
    let updatedAt: Date
    let version: Int64

    init(_ model: FilamentSpoolModel) {
        self.model = model
        remainingWeightMG = model.remainingWeightMG
        statusRaw = model.statusRaw
        updatedAt = model.updatedAt
        version = model.version
    }

    func restore() {
        model.remainingWeightMG = remainingWeightMG
        model.statusRaw = statusRaw
        model.updatedAt = updatedAt
        model.version = version
    }
}

private struct UsageStateSnapshot {
    let model: JobFilamentUsageModel
    let slotIndex: Int
    let spoolID: UUID?
    let estimatedWeightMG: Int64?
    let confirmedWeightMG: Int64?
    let deductionStateRaw: String
    let updatedAt: Date
    let version: Int64
    let deletedAt: Date?

    init(_ model: JobFilamentUsageModel) {
        self.model = model
        slotIndex = model.slotIndex
        spoolID = model.spoolID
        estimatedWeightMG = model.estimatedWeightMG
        confirmedWeightMG = model.confirmedWeightMG
        deductionStateRaw = model.deductionStateRaw
        updatedAt = model.updatedAt
        version = model.version
        deletedAt = model.deletedAt
    }

    func restore() {
        model.slotIndex = slotIndex
        model.spoolID = spoolID
        model.estimatedWeightMG = estimatedWeightMG
        model.confirmedWeightMG = confirmedWeightMG
        model.deductionStateRaw = deductionStateRaw
        model.updatedAt = updatedAt
        model.version = version
        model.deletedAt = deletedAt
    }
}
