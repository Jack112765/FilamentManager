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
        let descriptor = FetchDescriptor<PrintJobModel>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }

    func pendingJobs() throws -> [PrintJobModel] {
        let pendingRaw = ImportState.pendingConfirmation.rawValue
        let descriptor = FetchDescriptor<PrintJobModel>(
            predicate: #Predicate { $0.deletedAt == nil && $0.importStateRaw == pendingRaw },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }

    func job(externalKey: String) throws -> PrintJobModel? {
        var descriptor = FetchDescriptor<PrintJobModel>(
            predicate: #Predicate { $0.externalJobKey == externalKey }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func job(id: UUID) throws -> PrintJobModel? {
        var descriptor = FetchDescriptor<PrintJobModel>(
            predicate: #Predicate { $0.id == id && $0.deletedAt == nil }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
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
        let descriptor = FetchDescriptor<JobFilamentUsageModel>(
            predicate: #Predicate { $0.jobID == jobID && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.slotIndex, order: .forward)]
        )
        return try context.fetch(descriptor)
    }

    func normalizedUsages(jobID: UUID) throws -> [JobFilamentUsageModel] {
        Self.normalizeUsages(try usages(jobID: jobID))
    }

    func normalizedUsagesByJobID() throws -> [UUID: [JobFilamentUsageModel]] {
        let descriptor = FetchDescriptor<JobFilamentUsageModel>(
            predicate: #Predicate { $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.slotIndex, order: .forward)]
        )
        let grouped = Dictionary(grouping: try context.fetch(descriptor), by: \.jobID)
        return grouped.mapValues(Self.normalizeUsages)
    }

    private static func normalizeUsages(_ sortedUsages: [JobFilamentUsageModel]) -> [JobFilamentUsageModel] {
        guard !sortedUsages.contains(where: { $0.slotIndex == 0 }),
              let legacy = sortedUsages.first(where: { $0.slotIndex == -1 })
        else { return sortedUsages.filter { $0.slotIndex >= 0 } }
        return [legacy] + sortedUsages.filter { $0.slotIndex > 0 }
    }

    func removeUnconfirmedManualJob(jobID: UUID) throws {
        guard let job = try job(id: jobID),
              job.importState == .pendingConfirmation,
              job.externalJobKey.hasPrefix("manual:")
        else { return }

        let jobUsages = try context.fetch(
            FetchDescriptor<JobFilamentUsageModel>(predicate: #Predicate { $0.jobID == jobID })
        )
        let relatedEntityIDs = [jobID] + jobUsages.map(\.id)
        var relatedOperations: [InventoryOperationModel] = []
        for entityID in relatedEntityIDs {
            relatedOperations.append(
                contentsOf: try context.fetch(
                    FetchDescriptor<InventoryOperationModel>(
                        predicate: #Predicate { $0.entityID == entityID }
                    )
                )
            )
        }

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
        guard let job = try job(id: jobID) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }

        let timestamp = Date.now
        let allUsages = try context.fetch(
            FetchDescriptor<JobFilamentUsageModel>(predicate: #Predicate { $0.jobID == jobID })
        )
        let retainedSlots = Set(allocations.map(\.slotIndex))
        var didChangeUsage = false

        try context.transaction {
            for usage in allUsages where usage.deletedAt == nil && !retainedSlots.contains(usage.slotIndex) {
                let baseVersion = usage.version
                usage.deletedAt = timestamp
                usage.updatedAt = timestamp
                usage.version += 1
                didChangeUsage = true
                record(
                    kind: .edit,
                    entityID: usage.id,
                    version: baseVersion,
                    operationID: Self.usageMutationOperationID(
                        jobID: jobID,
                        slotIndex: usage.slotIndex,
                        version: usage.version,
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
                    didChangeUsage = true
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: baseVersion,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: allocation.slotIndex,
                            version: usage.version,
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
                    didChangeUsage = true
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: 0,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: allocation.slotIndex,
                            version: usage.version,
                            value: "pending:\(allocation.spoolID.uuidString.lowercased()):\(storedWeight)"
                        )
                    )
                }
            }

            if job.colorMode != mode || didChangeUsage {
                let jobBaseVersion = job.version
                job.colorMode = mode
                job.importState = .pendingConfirmation
                job.updatedAt = timestamp
                job.version += 1
                record(
                    kind: .edit,
                    entityID: job.id,
                    version: jobBaseVersion,
                    operationID: StableUUID.make(
                        namespace: "job-pending-mutation",
                        value: "\(jobID.uuidString.lowercased()):v\(job.version):\(mode.rawValue)"
                    )
                )
            }
        }
    }

    /// 批量确认前预校验跨任务累计库存是否充足（已确认过的幂等任务不重复计入扣减量）。
    func validateBatchAllocations(
        _ batch: [(externalKey: String, mode: PrintColorMode, allocations: [FilamentAllocation])]
    ) throws {
        var requiredBySpoolID: [UUID: Decimal] = [:]
        for item in batch {
            try FilamentAllocationValidator.validate(mode: item.mode, allocations: item.allocations)
            if let existing = try job(externalKey: item.externalKey) {
                if existing.importState != .pendingConfirmation {
                    continue
                }
                let jobOperationID = StableUUID.make(
                    namespace: "confirmed-print-job",
                    value: existing.id.uuidString.lowercased()
                )
                if try operations.operation(id: jobOperationID) != nil {
                    continue
                }
            }
            for allocation in item.allocations {
                requiredBySpoolID[allocation.spoolID, default: 0] += allocation.weightG
            }
        }
        guard !requiredBySpoolID.isEmpty else { return }

        let archivedRaw = SpoolStatus.archived.rawValue
        let activeSpools = try context.fetch(
            FetchDescriptor<FilamentSpoolModel>(
                predicate: #Predicate { $0.deletedAt == nil && $0.statusRaw != archivedRaw }
            )
        )
        let spoolsByID = Dictionary(uniqueKeysWithValues: activeSpools.map { ($0.id, $0) })
        for (spoolID, totalWeight) in requiredBySpoolID {
            guard let spool = spoolsByID[spoolID] else {
                throw JobRepositoryError.spoolNotFound
            }
            guard spool.remainingWeightG >= totalWeight else {
                throw JobRepositoryError.insufficientInventory
            }
        }
    }

    func ignorePendingJob(jobID: UUID) throws {
        guard let job = try job(id: jobID) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }

        let timestamp = Date.now
        let usages = try context.fetch(
            FetchDescriptor<JobFilamentUsageModel>(predicate: #Predicate { $0.jobID == jobID })
        )
        let jobBaseVersion = job.version

        try context.transaction {
            for usage in usages where usage.deletedAt == nil {
                let usageBaseVersion = usage.version
                usage.deductionState = .rejected
                usage.deletedAt = timestamp
                usage.updatedAt = timestamp
                usage.version += 1
                record(
                    kind: .edit,
                    entityID: usage.id,
                    version: usageBaseVersion,
                    operationID: Self.usageMutationOperationID(
                        jobID: jobID,
                        slotIndex: usage.slotIndex,
                        version: usage.version,
                        value: "ignored"
                    )
                )
            }

            job.importState = .confirmed
            job.updatedAt = timestamp
            job.version += 1
            record(
                kind: .edit,
                entityID: job.id,
                version: jobBaseVersion,
                operationID: StableUUID.make(
                    namespace: "ignored-print-job",
                    value: "\(jobID.uuidString.lowercased()):v\(job.version)"
                )
            )
        }
    }

    @discardableResult
    func ignoreAllPendingJobs() throws -> Int {
        let pending = try pendingJobs()
        for item in pending {
            try ignorePendingJob(jobID: item.id)
        }
        return pending.count
    }

    func revertConfirmedJob(jobID: UUID) throws {
        guard let job = try job(id: jobID) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .confirmed else { return }

        let allSpools = try context.fetch(FetchDescriptor<FilamentSpoolModel>())
        let spoolsByID = Dictionary(uniqueKeysWithValues: allSpools.map { ($0.id, $0) })
        let allUsages = try context.fetch(
            FetchDescriptor<JobFilamentUsageModel>(predicate: #Predicate { $0.jobID == jobID })
        )

        let spoolSnapshots = allUsages.compactMap { usage -> SpoolStateSnapshot? in
            guard usage.deletedAt == nil,
                  usage.deductionState == .applied,
                  let spoolID = usage.spoolID,
                  let spool = spoolsByID[spoolID]
            else { return nil }
            return SpoolStateSnapshot(spool)
        }
        let usageSnapshots = allUsages.map(UsageStateSnapshot.init)
        let jobBaseVersion = job.version
        let jobOriginalState = job.importStateRaw
        let jobOriginalUpdatedAt = job.updatedAt
        let timestamp = Date.now

        do {
            try context.transaction {
                for usage in allUsages where usage.deletedAt == nil && usage.deductionState == .applied {
                    if let spoolID = usage.spoolID,
                       let refundG = usage.confirmedWeightG,
                       refundG > 0,
                       let spool = spoolsByID[spoolID],
                       spool.deletedAt == nil {
                        let restoredG = spool.remainingWeightG + refundG
                        let spoolBaseVersion = spool.version
                        spool.remainingWeightMG = try WeightStorage.milligrams(from: restoredG)
                        if spool.status == .empty && restoredG > 0 {
                            spool.status = .inUse
                        }
                        spool.version += 1
                        spool.updatedAt = timestamp
                        record(
                            kind: .edit,
                            entityID: spool.id,
                            version: spoolBaseVersion,
                            operationID: StableUUID.make(
                                namespace: "reverted-print-deduction",
                                value: "\(jobID.uuidString.lowercased()):\(usage.slotIndex):sv\(spool.version)"
                            )
                        )
                    }

                    let usageBaseVersion = usage.version
                    usage.estimatedWeightMG = usage.confirmedWeightMG ?? usage.estimatedWeightMG
                    usage.confirmedWeightMG = nil
                    usage.deductionState = .pending
                    usage.updatedAt = timestamp
                    usage.version += 1
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: usageBaseVersion,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: usage.slotIndex,
                            version: usage.version,
                            value: "reverted"
                        )
                    )
                }

                job.importState = .pendingConfirmation
                job.updatedAt = timestamp
                job.version += 1
                record(
                    kind: .edit,
                    entityID: job.id,
                    version: jobBaseVersion,
                    operationID: StableUUID.make(
                        namespace: "reverted-print-job",
                        value: "\(jobID.uuidString.lowercased()):v\(job.version)"
                    )
                )
            }
        } catch {
            context.rollback()
            for snapshot in spoolSnapshots { snapshot.restore() }
            for snapshot in usageSnapshots { snapshot.restore() }
            job.importStateRaw = jobOriginalState
            job.version = jobBaseVersion
            job.updatedAt = jobOriginalUpdatedAt
            throw error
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
        guard let job = try job(id: jobID) else {
            throw JobRepositoryError.jobNotFound
        }
        guard job.importState == .pendingConfirmation else { return }
        let jobOperationID = StableUUID.make(
            namespace: "confirmed-print-job",
            value: "\(jobID.uuidString.lowercased()):v\(job.version + 1)"
        )
        if try operations.operation(id: jobOperationID) != nil { return }

        let archivedRaw = SpoolStatus.archived.rawValue
        let activeSpools = try context.fetch(
            FetchDescriptor<FilamentSpoolModel>(
                predicate: #Predicate { $0.deletedAt == nil && $0.statusRaw != archivedRaw }
            )
        )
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

        let allUsages = try context.fetch(
            FetchDescriptor<JobFilamentUsageModel>(predicate: #Predicate { $0.jobID == jobID })
        )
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
                    let usageBaseVersion = usage.version
                    usage.deletedAt = timestamp
                    usage.updatedAt = timestamp
                    usage.version += 1
                    record(
                        kind: .edit,
                        entityID: usage.id,
                        version: usageBaseVersion,
                        operationID: Self.usageMutationOperationID(
                            jobID: jobID,
                            slotIndex: usage.slotIndex,
                            version: usage.version,
                            value: "deleted"
                        )
                    )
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
                                version: usage.version,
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
                                version: usage.version,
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
                            slotIndex: allocation.slotIndex,
                            spoolVersion: spool.version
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

    private static func deductionOperationID(
        jobID: UUID,
        slotIndex: Int,
        spoolVersion: Int64
    ) -> UUID {
        StableUUID.make(
            namespace: "confirmed-print-deduction",
            value: "\(jobID.uuidString.lowercased()):\(slotIndex):sv\(spoolVersion)"
        )
    }

    private static func usageMutationOperationID(
        jobID: UUID,
        slotIndex: Int,
        version: Int64,
        value: String
    ) -> UUID {
        StableUUID.make(
            namespace: "job-filament-usage-mutation",
            value: "\(jobID.uuidString.lowercased()):\(slotIndex):v\(version):\(value)"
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
