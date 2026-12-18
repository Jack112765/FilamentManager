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
        let latest = max(0, (try operations.nextHubSequence()) - 1)
        return SyncSnapshot(
            spools: try context.fetch(FetchDescriptor<FilamentSpoolModel>()).map(SpoolDTO.init),
            templates: try context.fetch(FetchDescriptor<FilamentTemplateModel>()).map(TemplateDTO.init),
            slots: try context.fetch(
                FetchDescriptor<CFSSlotAssignmentModel>(predicate: #Predicate { $0.deletedAt == nil })
            ).map(SlotDTO.init),
            jobs: try context.fetch(
                FetchDescriptor<PrintJobModel>(predicate: #Predicate { $0.deletedAt == nil })
            ).map(JobDTO.init),
            usages: try context.fetch(FetchDescriptor<JobFilamentUsageModel>())
                .map(JobUsageDTO.init),
            latestHubSequence: latest
        )
    }

    func applySnapshot(_ snapshot: SyncSnapshot) throws {
        guard role == .client else { throw SyncEngineError.wrongRole }
        var cache = try EntityLookupCache(context: context)
        for spool in snapshot.spools { try applySpool(spool, cache: &cache) }
        for template in snapshot.templates { try applyTemplate(template, cache: &cache) }
        for slot in snapshot.slots { try applySlot(slot, cache: &cache) }
        for job in snapshot.jobs { try applyJob(job, cache: &cache) }
        for usage in snapshot.usages { try applyJobUsage(usage, cache: &cache) }
        try context.save()
        lastHubSequence = snapshot.latestHubSequence
    }

    func pendingOperations() throws -> [OperationDTO] {
        let pending = try operations.pendingOperations()
        guard !pending.isEmpty else { return [] }
        let cache = try EntityLookupCache(context: context)
        return pending.map { operation in
            OperationDTO(
                operationID: operation.operationID,
                deviceID: operation.deviceID,
                kind: operation.kindRaw,
                entityID: operation.entityID,
                baseVersion: operation.baseVersion,
                mutation: cache.mutation(for: operation.entityID),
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
        let latest = max(0, (try operations.nextHubSequence()) - 1)
        return SyncApplyResult(
            acknowledgedIDs: acknowledged,
            latestHubSequence: latest
        )
    }

    func changes(after sequence: Int64) throws -> [OperationDTO] {
        guard role == .hub else { throw SyncEngineError.wrongRole }
        try sequenceLocalHubOperations()
        let delta = try operations.changes(after: sequence)
        guard !delta.isEmpty else { return [] }
        let cache = try EntityLookupCache(context: context)
        return delta.map { operation in
            OperationDTO(
                operationID: operation.operationID,
                deviceID: operation.deviceID,
                kind: operation.kindRaw,
                entityID: operation.entityID,
                baseVersion: operation.baseVersion,
                mutation: cache.mutation(for: operation.entityID),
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

    func resetCheckpoint() {
        lastHubSequence = 0
    }

    private func sequenceLocalHubOperations() throws {
        guard role == .hub else { return }
        let unsequenced = try context.fetch(
            FetchDescriptor<InventoryOperationModel>(
                predicate: #Predicate { $0.hubSequence == nil },
                sortBy: [SortDescriptor(\.clientCreatedAt, order: .forward)]
            )
        )
        guard !unsequenced.isEmpty else { return }
        var sequence = (try operations.nextHubSequence()) - 1
        for operation in unsequenced {
            sequence += 1
            operation.hubSequence = sequence
            operation.acknowledgedAt = operation.acknowledgedAt ?? .now
        }
        try context.save()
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
        let targetID = dto.id
        var descriptor = FetchDescriptor<FilamentSpoolModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        try applySpool(dto, existing: existing)
    }

    private func applySpool(_ dto: SpoolDTO, cache: inout EntityLookupCache) throws {
        if let saved = try applySpool(dto, existing: cache.spools[dto.id]) {
            cache.spools[dto.id] = saved
        }
    }

    @discardableResult
    private func applySpool(_ dto: SpoolDTO, existing: FilamentSpoolModel?) throws -> FilamentSpoolModel? {
        let model: FilamentSpoolModel
        if let existing {
            guard existing.version <= dto.version else { return nil }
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
        return model
    }

    private func applyTemplate(_ dto: TemplateDTO) throws {
        let targetID = dto.id
        var descriptor = FetchDescriptor<FilamentTemplateModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        try applyTemplate(dto, existing: existing)
    }

    private func applyTemplate(_ dto: TemplateDTO, cache: inout EntityLookupCache) throws {
        if let saved = try applyTemplate(dto, existing: cache.templates[dto.id]) {
            cache.templates[dto.id] = saved
        }
    }

    @discardableResult
    private func applyTemplate(_ dto: TemplateDTO, existing: FilamentTemplateModel?) throws -> FilamentTemplateModel? {
        let model: FilamentTemplateModel
        if let existing {
            guard existing.version <= dto.version else { return nil }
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
        return model
    }

    private func applySlot(_ dto: SlotDTO) throws {
        let targetID = dto.id
        var descriptor = FetchDescriptor<CFSSlotAssignmentModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        applySlot(dto, existing: existing)
    }

    private func applySlot(_ dto: SlotDTO, cache: inout EntityLookupCache) throws {
        if let saved = applySlot(dto, existing: cache.slots[dto.id]) {
            cache.slots[dto.id] = saved
        }
    }

    @discardableResult
    private func applySlot(_ dto: SlotDTO, existing: CFSSlotAssignmentModel?) -> CFSSlotAssignmentModel? {
        let model = existing
            ?? CFSSlotAssignmentModel(id: dto.id, slotIndex: dto.slotIndex, spoolID: dto.spoolID)
        if model.modelContext == nil { context.insert(model) }
        guard model.version <= dto.version else { return nil }
        model.slotIndex = dto.slotIndex
        model.spoolID = dto.spoolID
        model.sourceRaw = dto.source
        model.externalRFID = dto.externalRFID
        model.confidenceRaw = dto.confidence
        model.assignedAt = dto.assignedAt
        model.updatedAt = dto.updatedAt
        model.version = dto.version
        return model
    }

    private func applyJob(_ dto: JobDTO) throws {
        let targetID = dto.id
        let externalKey = dto.externalJobKey
        var descriptor = FetchDescriptor<PrintJobModel>(
            predicate: #Predicate { $0.id == targetID || $0.externalJobKey == externalKey }
        )
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        try applyJob(dto, existing: existing)
    }

    private func applyJob(_ dto: JobDTO, cache: inout EntityLookupCache) throws {
        let existing = cache.jobs[dto.id] ?? cache.jobsByExternalKey[dto.externalJobKey]
        if let saved = try applyJob(dto, existing: existing) {
            cache.jobs[saved.id] = saved
            cache.jobsByExternalKey[saved.externalJobKey] = saved
        }
    }

    @discardableResult
    private func applyJob(_ dto: JobDTO, existing: PrintJobModel?) throws -> PrintJobModel? {
        let model: PrintJobModel
        if let existing {
            guard existing.version <= dto.version else { return nil }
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
        return model
    }

    private func applyJobUsage(_ dto: JobUsageDTO) throws {
        let targetID = dto.id
        var descriptor = FetchDescriptor<JobFilamentUsageModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        descriptor.fetchLimit = 1
        let existing = try context.fetch(descriptor).first
        try applyJobUsage(dto, existing: existing)
    }

    private func applyJobUsage(_ dto: JobUsageDTO, cache: inout EntityLookupCache) throws {
        if let saved = try applyJobUsage(dto, existing: cache.usages[dto.id]) {
            cache.usages[dto.id] = saved
        }
    }

    @discardableResult
    private func applyJobUsage(_ dto: JobUsageDTO, existing: JobFilamentUsageModel?) throws -> JobFilamentUsageModel? {
        let model: JobFilamentUsageModel
        if let existing {
            guard existing.version <= dto.version else { return nil }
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
        return model
    }
}

/// 批量同步阶段的一次性实体索引缓存，避免为每条操作重复全表扫描。
@MainActor
private struct EntityLookupCache {
    var spools: [UUID: FilamentSpoolModel]
    var templates: [UUID: FilamentTemplateModel]
    var slots: [UUID: CFSSlotAssignmentModel]
    var jobs: [UUID: PrintJobModel]
    var jobsByExternalKey: [String: PrintJobModel]
    var usages: [UUID: JobFilamentUsageModel]

    init(context: ModelContext) throws {
        let spoolList = try context.fetch(FetchDescriptor<FilamentSpoolModel>())
        let templateList = try context.fetch(FetchDescriptor<FilamentTemplateModel>())
        let slotList = try context.fetch(FetchDescriptor<CFSSlotAssignmentModel>())
        let jobList = try context.fetch(FetchDescriptor<PrintJobModel>())
        let usageList = try context.fetch(FetchDescriptor<JobFilamentUsageModel>())

        spools = Dictionary(spoolList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        templates = Dictionary(templateList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        slots = Dictionary(slotList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        jobs = Dictionary(jobList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        jobsByExternalKey = Dictionary(
            jobList.map { ($0.externalJobKey, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        usages = Dictionary(usageList.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func mutation(for entityID: UUID) -> SyncMutation? {
        if let model = spools[entityID] { return .upsertSpool(SpoolDTO(model)) }
        if let model = templates[entityID] { return .upsertTemplate(TemplateDTO(model)) }
        if let model = slots[entityID] { return .upsertSlot(SlotDTO(model)) }
        if let model = jobs[entityID] { return .upsertJob(JobDTO(model)) }
        if let model = usages[entityID] { return .upsertJobUsage(JobUsageDTO(model)) }
        return nil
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
