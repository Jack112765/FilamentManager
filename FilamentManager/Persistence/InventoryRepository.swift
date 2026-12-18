import Foundation
import SwiftData

enum InventoryRepositoryError: Error, Equatable {
    case invalidDraft
    case spoolNotFound
    case invalidCalibration
    case duplicateOperationWithoutEntity
}

@MainActor
final class InventoryRepository {
    private let context: ModelContext
    private let operations: OperationRepository

    init(context: ModelContext, deviceID: UUID = DeviceIdentity.current) {
        self.context = context
        operations = OperationRepository(context: context, deviceID: deviceID)
    }

    func activeSpools() throws -> [FilamentSpoolModel] {
        let archivedRaw = SpoolStatus.archived.rawValue
        let descriptor = FetchDescriptor<FilamentSpoolModel>(
            predicate: #Predicate { $0.deletedAt == nil && $0.statusRaw != archivedRaw },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return try context.fetch(descriptor)
    }

    func allSpools() throws -> [FilamentSpoolModel] {
        try context.fetch(FetchDescriptor<FilamentSpoolModel>())
    }

    func spool(id: UUID) throws -> FilamentSpoolModel? {
        var descriptor = FetchDescriptor<FilamentSpoolModel>(
            predicate: #Predicate { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    @discardableResult
    func createSpool(_ draft: SpoolDraft, operationID: UUID) throws -> FilamentSpoolModel {
        if let existing = try operations.operation(id: operationID) {
            guard let spool = try spool(id: existing.entityID) else {
                throw InventoryRepositoryError.duplicateOperationWithoutEntity
            }
            return spool
        }
        guard draft.isValid else { throw InventoryRepositoryError.invalidDraft }
        let spool = try FilamentSpoolModel(draft: draft)
        context.insert(spool)
        record(kind: .create, entityID: spool.id, version: 0, operationID: operationID)
        try context.save()
        return spool
    }

    func updateSpool(id: UUID, patch: SpoolPatch, operationID: UUID) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let spool = try spool(id: id) else { throw InventoryRepositoryError.spoolNotFound }
        let baseVersion = spool.version
        if let value = patch.brand { spool.brand = value }
        if let value = patch.productLine { spool.productLine = value }
        if let value = patch.materialType { spool.materialTypeRaw = value.rawValue }
        if let value = patch.colorName { spool.colorName = value }
        if let value = patch.colorHex { spool.colorHex = value }
        if let value = patch.notes { spool.notes = value }
        if let value = patch.lotNumber { spool.lotNumber = value }
        if let value = patch.status { spool.status = value }
        spool.version += 1
        spool.updatedAt = .now
        record(kind: .edit, entityID: id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    func replaceSpool(id: UUID, with draft: SpoolDraft, operationID: UUID) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard draft.isValid else { throw InventoryRepositoryError.invalidDraft }
        guard let spool = try spool(id: id) else { throw InventoryRepositoryError.spoolNotFound }
        let baseVersion = spool.version
        spool.brand = draft.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        spool.productLine = draft.productLine.trimmingCharacters(in: .whitespacesAndNewlines)
        spool.materialTypeRaw = draft.materialType.rawValue
        spool.colorName = draft.colorName.trimmingCharacters(in: .whitespacesAndNewlines)
        spool.colorHex = draft.colorHex
        spool.diameterMM = NSDecimalNumber(decimal: draft.diameterMM).doubleValue
        spool.densityGPerCM3 = NSDecimalNumber(decimal: draft.densityGPerCM3).doubleValue
        spool.nominalWeightMG = try WeightStorage.milligrams(from: draft.nominalNetWeightG)
        spool.remainingWeightMG = try WeightStorage.milligrams(from: draft.remainingWeightG)
        spool.emptySpoolWeightMG = try draft.emptySpoolWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        spool.lotNumber = draft.lotNumber
        spool.notes = draft.notes
        spool.status = draft.status
        spool.updatedAt = .now
        spool.version += 1
        record(kind: .edit, entityID: id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    func calibrate(id: UUID, netWeightG: Decimal, operationID: UUID) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let spool = try spool(id: id) else { throw InventoryRepositoryError.spoolNotFound }
        guard InventoryRules.validateCalibration(
            netWeightG: netWeightG,
            nominalWeightG: spool.nominalNetWeightG
        ) != .invalidNegative else {
            throw InventoryRepositoryError.invalidCalibration
        }
        let baseVersion = spool.version
        spool.remainingWeightMG = try WeightStorage.milligrams(from: netWeightG)
        spool.status = netWeightG == 0 ? .empty : .open
        spool.version += 1
        spool.updatedAt = .now
        record(kind: .calibration, entityID: id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    func deduct(
        id: UUID,
        weightG: Decimal,
        operationID: UUID
    ) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let spool = try spool(id: id) else { throw InventoryRepositoryError.spoolNotFound }
        let remaining = spool.remainingWeightG - weightG
        guard remaining >= 0 else { throw InventoryRepositoryError.invalidCalibration }
        let baseVersion = spool.version
        spool.remainingWeightMG = try WeightStorage.milligrams(from: remaining)
        spool.status = remaining == 0 ? .empty : .inUse
        spool.version += 1
        spool.updatedAt = .now
        record(kind: .printDeduction, entityID: id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    /// 将耗材注销为“已耗尽”，保留数据库记录与历史关联，同时自动解绑占用的 CFS 槽位。
    func markDepleted(id: UUID, operationID: UUID) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let spool = try spool(id: id), spool.deletedAt == nil else {
            throw InventoryRepositoryError.spoolNotFound
        }
        let now = Date.now
        let baseVersion = spool.version
        spool.remainingWeightMG = 0
        spool.status = .empty
        spool.deletedAt = nil
        spool.version += 1
        spool.updatedAt = now
        record(kind: .edit, entityID: id, version: baseVersion, operationID: operationID)
        try unassignOccupiedCFSSlots(
            for: id,
            namespace: "deplete-unassign-slot",
            operationID: operationID,
            now: now
        )
        try context.save()
    }

    func archive(id: UUID, operationID: UUID) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let spool = try spool(id: id) else { throw InventoryRepositoryError.spoolNotFound }
        let now = Date.now
        let baseVersion = spool.version
        spool.status = .archived
        spool.deletedAt = now
        spool.version += 1
        spool.updatedAt = now
        record(kind: .archive, entityID: id, version: baseVersion, operationID: operationID)

        // 归档耗材时自动解绑其占用的 CFS 槽位，避免界面与同步数据残留脏引用。
        try unassignOccupiedCFSSlots(
            for: id,
            namespace: "archive-unassign-slot",
            operationID: operationID,
            now: now
        )

        try context.save()
    }

    private func unassignOccupiedCFSSlots(
        for spoolID: UUID,
        namespace: String,
        operationID: UUID,
        now: Date
    ) throws {
        let slotDescriptor = FetchDescriptor<CFSSlotAssignmentModel>(
            predicate: #Predicate { $0.deletedAt == nil && $0.spoolID == spoolID }
        )
        for assignment in try context.fetch(slotDescriptor) {
            let slotBaseVersion = assignment.version
            assignment.spoolID = nil
            assignment.updatedAt = now
            assignment.version += 1
            record(
                kind: .slotAssignment,
                entityID: assignment.id,
                version: slotBaseVersion,
                operationID: StableUUID.make(
                    namespace: namespace,
                    value: "\(operationID.uuidString.lowercased()):\(assignment.id.uuidString.lowercased())"
                )
            )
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
}
