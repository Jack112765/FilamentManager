import Foundation
import SwiftData

enum SyncRole: Sendable {
    case hub
    case client
}

struct SyncApplyResult: Equatable, Sendable {
    let acknowledgedIDs: [UUID]
    let latestHubSequence: Int64
}

enum SyncEngineError: Error, Equatable {
    case wrongRole
    case missingMutation
}

@MainActor
final class SyncEngine {
    let role: SyncRole
    private let context: ModelContext
    private let operations: OperationRepository
    private let checkpointKey: String
    private(set) var lastHubSequence: Int64 {
        didSet { UserDefaults.standard.set(lastHubSequence, forKey: checkpointKey) }
    }

    init(role: SyncRole, context: ModelContext, deviceID: UUID) {
        self.role = role
        self.context = context
        operations = OperationRepository(context: context, deviceID: deviceID)
        checkpointKey = "filament-manager-hub-sequence-\(deviceID.uuidString)"
        lastHubSequence = Int64(UserDefaults.standard.integer(forKey: checkpointKey))
    }

    func makeSnapshot() throws -> SyncSnapshot {
        try sequenceLocalHubOperations()
        let latest = try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .compactMap(\.hubSequence)
            .max() ?? 0
        return SyncSnapshot(
            spools: try context.fetch(FetchDescriptor<FilamentSpoolModel>()).map(SpoolDTO.init),
            templates: try context.fetch(FetchDescriptor<FilamentTemplateModel>()).map(TemplateDTO.init),
            slots: try context.fetch(FetchDescriptor<CFSSlotAssignmentModel>())
                .filter { $0.deletedAt == nil }
                .map(SlotDTO.init),
            jobs: try context.fetch(FetchDescriptor<PrintJobModel>())
                .filter { $0.deletedAt == nil }
                .map(JobDTO.init),
            usages: try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
                .map(JobUsageDTO.init),
            latestHubSequence: latest
        )
    }

    func applySnapshot(_ snapshot: SyncSnapshot) throws {
        guard role == .client else { throw SyncEngineError.wrongRole }
        for spool in snapshot.spools { try apply(.upsertSpool(spool)) }
        for template in snapshot.templates { try apply(.upsertTemplate(template)) }
        for slot in snapshot.slots { try apply(.upsertSlot(slot)) }
        for job in snapshot.jobs { try apply(.upsertJob(job)) }
        for usage in snapshot.usages { try apply(.upsertJobUsage(usage)) }
        try context.save()
        lastHubSequence = snapshot.latestHubSequence
    }

    func pendingOperations() throws -> [OperationDTO] {
        try operations.pendingOperations().map { operation in
            OperationDTO(
                operationID: operation.operationID,
                deviceID: operation.deviceID,
                kind: operation.kindRaw,
                entityID: operation.entityID,
                baseVersion: operation.baseVersion,
                mutation: try mutation(for: operation.entityID),
                clientCreatedAt: operation.clientCreatedAt,
                hubSequence: operation.hubSequence
            )
        }
    }

    func receiveClientOperations(_ incoming: [OperationDTO]) throws -> SyncApplyResult {
        guard role == .hub else { throw SyncEngineError.wrongRole }
        try sequenceLocalHubOperations()
        var acknowledged: [UUID] = []
        for operation in incoming {
            if try operations.operation(id: operation.operationID) != nil {
                acknowledged.append(operation.operationID)
                continue
            }
            guard let mutation = operation.mutation else {
                throw SyncEngineError.missingMutation
            }
            try apply(mutation)
            let sequence = try operations.nextHubSequence()
            context.insert(
                InventoryOperationModel(
                    operationID: operation.operationID,
                    deviceID: operation.deviceID,
                    kind: InventoryOperationKind(rawValue: operation.kind) ?? .edit,
                    entityID: operation.entityID,
                    baseVersion: operation.baseVersion,
                    payload: try JSONEncoder.sync.encode(mutation),
                    clientCreatedAt: operation.clientCreatedAt,
                    hubSequence: sequence
                )
            )
            try context.save()
            acknowledged.append(operation.operationID)
        }
        let latest = try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .compactMap(\.hubSequence)
            .max() ?? 0
        return SyncApplyResult(
            acknowledgedIDs: acknowledged,
            latestHubSequence: latest
        )
    }

    func changes(after sequence: Int64) throws -> [OperationDTO] {
        guard role == .hub else { throw SyncEngineError.wrongRole }
        try sequenceLocalHubOperations()
        return try operations.changes(after: sequence).map { operation in
            OperationDTO(
                operationID: operation.operationID,
                deviceID: operation.deviceID,
                kind: operation.kindRaw,
                entityID: operation.entityID,
                baseVersion: operation.baseVersion,
                mutation: try mutation(for: operation.entityID),
                clientCreatedAt: operation.clientCreatedAt,
                hubSequence: operation.hubSequence
            )
        }
    }

    func applyChanges(_ changes: ChangesDTO) throws {
        guard role == .client else { throw SyncEngineError.wrongRole }
        let sorted = changes.operations.sorted { ($0.hubSequence ?? 0) < ($1.hubSequence ?? 0) }
        for operation in sorted {
            if let sequence = operation.hubSequence,
               sequence > lastHubSequence + 1 {
                throw SyncChunkError.missingChunk
            }
            guard let mutation = operation.mutation else {
                throw SyncEngineError.missingMutation
            }
            try apply(mutation)
            if let existing = try operations.operation(id: operation.operationID) {
                existing.hubSequence = operation.hubSequence
                existing.acknowledgedAt = existing.acknowledgedAt ?? .now
            } else {
                context.insert(
                    InventoryOperationModel(
                        operationID: operation.operationID,
                        deviceID: operation.deviceID,
                        kind: InventoryOperationKind(rawValue: operation.kind) ?? .edit,
                        entityID: operation.entityID,
                        baseVersion: operation.baseVersion,
                        payload: try JSONEncoder.sync.encode(mutation),
                        clientCreatedAt: operation.clientCreatedAt,
                        hubSequence: operation.hubSequence
                    )
                )
            }
            if let sequence = operation.hubSequence {
                lastHubSequence = max(lastHubSequence, sequence)
            }
        }
        lastHubSequence = max(lastHubSequence, changes.latestHubSequence)
        try context.save()
    }

    func acknowledge(_ acknowledgment: AcknowledgmentDTO) throws {
        try operations.acknowledge(ids: Set(acknowledgment.operationIDs))
    }

    private func sequenceLocalHubOperations() throws {
        guard role == .hub else { return }
        let all = try context.fetch(FetchDescriptor<InventoryOperationModel>())
        var sequence = all.compactMap(\.hubSequence).max() ?? 0
        let unsequenced = all
            .filter { $0.hubSequence == nil }
            .sorted { $0.clientCreatedAt < $1.clientCreatedAt }
        guard !unsequenced.isEmpty else { return }
        for operation in unsequenced {
            sequence += 1
            operation.hubSequence = sequence
            operation.acknowledgedAt = operation.acknowledgedAt ?? .now
        }
        try context.save()
    }

    private func mutation(for entityID: UUID) throws -> SyncMutation? {
        if let model = try context.fetch(FetchDescriptor<FilamentSpoolModel>())
            .first(where: { $0.id == entityID }) {
            return .upsertSpool(SpoolDTO(model))
        }
        if let model = try context.fetch(FetchDescriptor<FilamentTemplateModel>())
            .first(where: { $0.id == entityID }) {
            return .upsertTemplate(TemplateDTO(model))
        }
        if let model = try context.fetch(FetchDescriptor<CFSSlotAssignmentModel>())
            .first(where: { $0.id == entityID }) {
            return .upsertSlot(SlotDTO(model))
        }
        if let model = try context.fetch(FetchDescriptor<PrintJobModel>())
            .first(where: { $0.id == entityID }) {
            return .upsertJob(JobDTO(model))
        }
        if let model = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
            .first(where: { $0.id == entityID }) {
            return .upsertJobUsage(JobUsageDTO(model))
        }
        return nil
    }

    private func apply(_ mutation: SyncMutation) throws {
        switch mutation {
        case .upsertSpool(let dto): try applySpool(dto)
        case .upsertTemplate(let dto): try applyTemplate(dto)
        case .upsertSlot(let dto): try applySlot(dto)
        case .upsertJob(let dto): try applyJob(dto)
        case .upsertJobUsage(let dto): try applyJobUsage(dto)
        }
    }

    private func applySpool(_ dto: SpoolDTO) throws {
        let models = try context.fetch(FetchDescriptor<FilamentSpoolModel>())
        let model: FilamentSpoolModel
        if let existing = models.first(where: { $0.id == dto.id }) {
            guard existing.version <= dto.version else { return }
            model = existing
        } else {
            model = try FilamentSpoolModel(
                id: dto.id,
                draft: SpoolDraft(
                    brand: dto.brand,
                    productLine: dto.productLine,
                    materialType: MaterialType(rawValue: dto.materialType),
                    colorName: dto.colorName,
                    colorHex: dto.colorHex,
                    diameterMM: Decimal(dto.diameterMM),
                    densityGPerCM3: Decimal(dto.densityGPerCM3),
                    nominalNetWeightG: WeightStorage.grams(from: dto.nominalWeightMG),
                    remainingWeightG: WeightStorage.grams(from: dto.remainingWeightMG),
                    emptySpoolWeightG: dto.emptySpoolWeightMG.map { WeightStorage.grams(from: $0) },
                    lotNumber: dto.lotNumber,
                    notes: dto.notes,
                    status: SpoolStatus(rawValue: dto.status) ?? .open
                ),
                now: dto.createdAt
            )
            context.insert(model)
        }
        model.brand = dto.brand
        model.productLine = dto.productLine
        model.materialTypeRaw = dto.materialType
        model.colorName = dto.colorName
        model.colorHex = dto.colorHex
        model.diameterMM = dto.diameterMM
        model.densityGPerCM3 = dto.densityGPerCM3
        model.nominalWeightMG = dto.nominalWeightMG
        model.remainingWeightMG = dto.remainingWeightMG
        model.emptySpoolWeightMG = dto.emptySpoolWeightMG
        model.lotNumber = dto.lotNumber
        model.notes = dto.notes
        model.statusRaw = dto.status
        model.createdAt = dto.createdAt
        model.updatedAt = dto.updatedAt
        model.version = dto.version
        model.deletedAt = dto.deletedAt
    }

    private func applyTemplate(_ dto: TemplateDTO) throws {
        let models = try context.fetch(FetchDescriptor<FilamentTemplateModel>())
        let model: FilamentTemplateModel
        if let existing = models.first(where: { $0.id == dto.id }) {
            guard existing.version <= dto.version else { return }
            model = existing
        } else {
            model = try FilamentTemplateModel(
                id: dto.id,
                draft: TemplateDraft(
                    name: dto.name,
                    brand: dto.brand,
                    productLine: dto.productLine,
                    materialType: MaterialType(rawValue: dto.materialType),
                    diameterMM: Decimal(dto.diameterMM),
                    densityGPerCM3: Decimal(dto.densityGPerCM3),
                    nominalNetWeightG: WeightStorage.grams(from: dto.nominalWeightMG),
                    emptySpoolWeightG: dto.emptySpoolWeightMG.map { WeightStorage.grams(from: $0) }
                ),
                now: dto.createdAt
            )
            context.insert(model)
        }
        model.name = dto.name
        model.brand = dto.brand
        model.productLine = dto.productLine
        model.materialTypeRaw = dto.materialType
        model.diameterMM = dto.diameterMM
        model.densityGPerCM3 = dto.densityGPerCM3
        model.nominalWeightMG = dto.nominalWeightMG
        model.emptySpoolWeightMG = dto.emptySpoolWeightMG
        model.createdAt = dto.createdAt
        model.updatedAt = dto.updatedAt
        model.version = dto.version
        model.deletedAt = dto.deletedAt
    }

    private func applySlot(_ dto: SlotDTO) throws {
        let models = try context.fetch(FetchDescriptor<CFSSlotAssignmentModel>())
        let model = models.first(where: { $0.id == dto.id })
            ?? CFSSlotAssignmentModel(id: dto.id, slotIndex: dto.slotIndex, spoolID: dto.spoolID)
        if model.modelContext == nil { context.insert(model) }
        guard model.version <= dto.version else { return }
        model.slotIndex = dto.slotIndex
        model.spoolID = dto.spoolID
        model.sourceRaw = dto.source
        model.externalRFID = dto.externalRFID
        model.confidenceRaw = dto.confidence
        model.assignedAt = dto.assignedAt
        model.updatedAt = dto.updatedAt
        model.version = dto.version
    }

    private func applyJob(_ dto: JobDTO) throws {
        let models = try context.fetch(FetchDescriptor<PrintJobModel>())
        let model: PrintJobModel
        if let existing = models.first(where: { $0.id == dto.id || $0.externalJobKey == dto.externalJobKey }) {
            guard existing.version <= dto.version else { return }
            model = existing
        } else {
            model = try PrintJobModel(
                id: dto.id,
                draft: PrintJobDraft(
                    printerID: dto.printerID,
                    externalJobKey: dto.externalJobKey,
                    filename: dto.filename,
                    status: PrintJobStatus(rawValue: dto.status) ?? .unknown,
                    startedAt: dto.startedAt,
                    endedAt: dto.endedAt,
                    printDurationSeconds: dto.printDurationSeconds,
                    totalFilamentLengthMM: dto.totalFilamentLengthMM.map { Decimal($0) },
                    totalEstimatedWeightG: dto.totalEstimatedWeightMG.map { WeightStorage.grams(from: $0) },
                    importState: ImportState(rawValue: dto.importState) ?? .pendingConfirmation,
                    colorMode: dto.colorMode.flatMap(PrintColorMode.init(rawValue:)) ?? .single
                ),
                now: dto.startedAt
            )
            context.insert(model)
        }
        model.statusRaw = dto.status
        model.endedAt = dto.endedAt
        model.printDurationSeconds = dto.printDurationSeconds
        model.totalFilamentLengthMM = dto.totalFilamentLengthMM
        model.totalEstimatedWeightMG = dto.totalEstimatedWeightMG
        model.importStateRaw = dto.importState
        model.colorModeRaw = dto.colorMode
        model.updatedAt = dto.updatedAt
        model.version = dto.version
    }

    private func applyJobUsage(_ dto: JobUsageDTO) throws {
        let models = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
        let model: JobFilamentUsageModel
        if let existing = models.first(where: { $0.id == dto.id }) {
            guard existing.version <= dto.version else { return }
            model = existing
        } else {
            model = try JobFilamentUsageModel(
                id: dto.id,
                jobID: dto.jobID,
                slotIndex: dto.slotIndex,
                spoolID: dto.spoolID,
                estimatedWeightG: dto.estimatedWeightMG.map { WeightStorage.grams(from: $0) },
                state: DeductionState(rawValue: dto.deductionState) ?? .pending
            )
            context.insert(model)
        }
        model.jobID = dto.jobID
        model.slotIndex = dto.slotIndex
        model.spoolID = dto.spoolID
        model.filamentLengthMM = dto.filamentLengthMM
        model.estimatedWeightMG = dto.estimatedWeightMG
        model.confirmedWeightMG = dto.confirmedWeightMG
        model.deductionStateRaw = dto.deductionState
        model.createdAt = dto.createdAt
        model.updatedAt = dto.updatedAt
        model.version = dto.version
        model.deletedAt = dto.deletedAt
    }
}

private extension SpoolDTO {
    init(_ model: FilamentSpoolModel) {
        self.init(
            id: model.id,
            brand: model.brand,
            productLine: model.productLine,
            materialType: model.materialTypeRaw,
            colorName: model.colorName,
            colorHex: model.colorHex,
            diameterMM: model.diameterMM,
            densityGPerCM3: model.densityGPerCM3,
            nominalWeightMG: model.nominalWeightMG,
            remainingWeightMG: model.remainingWeightMG,
            emptySpoolWeightMG: model.emptySpoolWeightMG,
            lotNumber: model.lotNumber,
            notes: model.notes,
            status: model.statusRaw,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt,
            version: model.version,
            deletedAt: model.deletedAt
        )
    }
}

private extension TemplateDTO {
    init(_ model: FilamentTemplateModel) {
        self.init(
            id: model.id,
            name: model.name,
            brand: model.brand,
            productLine: model.productLine,
            materialType: model.materialTypeRaw,
            diameterMM: model.diameterMM,
            densityGPerCM3: model.densityGPerCM3,
            nominalWeightMG: model.nominalWeightMG,
            emptySpoolWeightMG: model.emptySpoolWeightMG,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt,
            version: model.version,
            deletedAt: model.deletedAt
        )
    }
}

private extension SlotDTO {
    init(_ model: CFSSlotAssignmentModel) {
        self.init(
            id: model.id,
            slotIndex: model.slotIndex,
            spoolID: model.spoolID,
            source: model.sourceRaw,
            externalRFID: model.externalRFID,
            confidence: model.confidenceRaw,
            assignedAt: model.assignedAt,
            updatedAt: model.updatedAt,
            version: model.version
        )
    }
}

private extension JobDTO {
    init(_ model: PrintJobModel) {
        self.init(
            id: model.id,
            printerID: model.printerID,
            externalJobKey: model.externalJobKey,
            filename: model.filename,
            status: model.statusRaw,
            startedAt: model.startedAt,
            endedAt: model.endedAt,
            printDurationSeconds: model.printDurationSeconds,
            totalFilamentLengthMM: model.totalFilamentLengthMM,
            totalEstimatedWeightMG: model.totalEstimatedWeightMG,
            importState: model.importStateRaw,
            colorMode: model.colorModeRaw,
            updatedAt: model.updatedAt,
            version: model.version
        )
    }
}

private extension JobUsageDTO {
    init(_ model: JobFilamentUsageModel) {
        self.init(
            id: model.id,
            jobID: model.jobID,
            slotIndex: model.slotIndex,
            spoolID: model.spoolID,
            filamentLengthMM: model.filamentLengthMM,
            estimatedWeightMG: model.estimatedWeightMG,
            confirmedWeightMG: model.confirmedWeightMG,
            deductionState: model.deductionStateRaw,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt,
            version: model.version,
            deletedAt: model.deletedAt
        )
    }
}
