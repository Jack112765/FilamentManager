import Foundation
import SwiftData

@MainActor
final class TemplateRepository {
    private let context: ModelContext
    private let operations: OperationRepository

    init(context: ModelContext, deviceID: UUID = DeviceIdentity.current) {
        self.context = context
        operations = OperationRepository(context: context, deviceID: deviceID)
    }

    func activeTemplates() throws -> [FilamentTemplateModel] {
        let descriptor = FetchDescriptor<FilamentTemplateModel>(
            predicate: #Predicate { $0.deletedAt == nil }
        )
        return try context.fetch(descriptor)
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func template(id: UUID) throws -> FilamentTemplateModel? {
        var descriptor = FetchDescriptor<FilamentTemplateModel>(
            predicate: #Predicate { $0.id == id && $0.deletedAt == nil }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    @discardableResult
    func create(
        _ draft: TemplateDraft,
        operationID: UUID = UUID()
    ) throws -> FilamentTemplateModel {
        if let existingOperation = try operations.operation(id: operationID) {
            let entityID = existingOperation.entityID
            var descriptor = FetchDescriptor<FilamentTemplateModel>(
                predicate: #Predicate { $0.id == entityID }
            )
            descriptor.fetchLimit = 1
            if let existing = try context.fetch(descriptor).first {
                return existing
            }
        }
        let model = try FilamentTemplateModel(draft: draft)
        context.insert(model)
        record(kind: .create, entityID: model.id, version: 0, operationID: operationID)
        try context.save()
        return model
    }

    func update(
        id: UUID,
        draft: TemplateDraft,
        operationID: UUID = UUID()
    ) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let model = try template(id: id) else { return }
        let baseVersion = model.version
        model.name = draft.name
        model.brand = draft.brand
        model.productLine = draft.productLine
        model.materialTypeRaw = draft.materialType.rawValue
        model.diameterMM = NSDecimalNumber(decimal: draft.diameterMM).doubleValue
        model.densityGPerCM3 = NSDecimalNumber(decimal: draft.densityGPerCM3).doubleValue
        model.nominalWeightMG = try WeightStorage.milligrams(from: draft.nominalNetWeightG)
        model.emptySpoolWeightMG = try draft.emptySpoolWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        model.updatedAt = .now
        model.version += 1
        record(kind: .edit, entityID: id, version: baseVersion, operationID: operationID)
        try context.save()
    }

    func delete(id: UUID, operationID: UUID = UUID()) throws {
        guard try operations.operation(id: operationID) == nil else { return }
        guard let model = try template(id: id) else { return }
        let baseVersion = model.version
        model.deletedAt = .now
        model.updatedAt = .now
        model.version += 1
        record(kind: .archive, entityID: id, version: baseVersion, operationID: operationID)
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
