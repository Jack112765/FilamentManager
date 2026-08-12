import Foundation
import SwiftData

enum CFSSlotError: Error, Equatable {
    case invalidSlot
    case spoolNotFound
    case ineligibleSpool
    case occupied
}

@MainActor
final class CFSSlotService {
    private let context: ModelContext
    private let operations: OperationRepository

    init(context: ModelContext, deviceID: UUID = DeviceIdentity.current) {
        self.context = context
        operations = OperationRepository(context: context, deviceID: deviceID)
    }

    func assignments() throws -> [CFSSlotAssignmentModel] {
        try context.fetch(FetchDescriptor<CFSSlotAssignmentModel>())
            .filter { $0.deletedAt == nil && $0.cfsUnitIndex == 0 }
            .sorted { $0.slotIndex < $1.slotIndex }
    }

    func assignment(for slotIndex: Int) throws -> CFSSlotAssignmentModel? {
        try assignments().first { $0.slotIndex == slotIndex }
    }

    func assign(
        spoolID: UUID,
        to slotIndex: Int,
        operationID: UUID,
        replacingOccupied: Bool = true
    ) throws {
        guard (0...3).contains(slotIndex) else { throw CFSSlotError.invalidSlot }
        guard try operations.operation(id: operationID) == nil else { return }
        let spools = try context.fetch(FetchDescriptor<FilamentSpoolModel>())
        guard let spool = spools.first(where: { $0.id == spoolID }) else {
            throw CFSSlotError.spoolNotFound
        }
        guard spool.deletedAt == nil, spool.status != .empty, spool.status != .archived else {
            throw CFSSlotError.ineligibleSpool
        }

        let allAssignments = try assignments()
        if let occupied = allAssignments.first(where: {
            $0.slotIndex == slotIndex && $0.spoolID != nil && $0.spoolID != spoolID
        }), !replacingOccupied {
            _ = occupied
            throw CFSSlotError.occupied
        }

        for old in allAssignments where old.spoolID == spoolID && old.slotIndex != slotIndex {
            let oldVersion = old.version
            old.spoolID = nil
            old.updatedAt = .now
            old.version += 1
            record(entityID: old.id, version: oldVersion, operationID: UUID())
        }

        let target: CFSSlotAssignmentModel
        if let existing = allAssignments.first(where: { $0.slotIndex == slotIndex }) {
            target = existing
            target.spoolID = spoolID
            target.source = .manual
            target.confidence = .confirmed
            target.updatedAt = .now
            target.version += 1
        } else {
            target = CFSSlotAssignmentModel(slotIndex: slotIndex, spoolID: spoolID)
            context.insert(target)
        }

        record(
            entityID: target.id,
            version: max(0, target.version - 1),
            operationID: operationID
        )
        try context.save()
    }

    func unassign(slotIndex: Int, operationID: UUID) throws {
        guard (0...3).contains(slotIndex) else { throw CFSSlotError.invalidSlot }
        guard try operations.operation(id: operationID) == nil else { return }
        let target = try assignment(for: slotIndex)
            ?? CFSSlotAssignmentModel(slotIndex: slotIndex, spoolID: nil)
        if target.modelContext == nil { context.insert(target) }
        target.spoolID = nil
        target.source = .manual
        target.confidence = .confirmed
        target.updatedAt = .now
        target.version += 1
        record(
            entityID: target.id,
            version: max(0, target.version - 1),
            operationID: operationID
        )
        try context.save()
    }

    private func record(entityID: UUID, version: Int64, operationID: UUID) {
        context.insert(
            InventoryOperationModel(
                operationID: operationID,
                deviceID: operations.deviceID,
                kind: .slotAssignment,
                entityID: entityID,
                baseVersion: version
            )
        )
    }
}
