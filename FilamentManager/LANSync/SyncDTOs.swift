import Foundation

struct SpoolDTO: Codable, Equatable, Sendable {
    let id: UUID
    let brand: String
    let productLine: String
    let materialType: String
    let colorName: String
    let colorHex: String
    let diameterMM: Double
    let densityGPerCM3: Double
    let nominalWeightMG: Int64
    let remainingWeightMG: Int64
    let emptySpoolWeightMG: Int64?
    let lotNumber: String
    let notes: String
    let status: String
    let createdAt: Date
    let updatedAt: Date
    let version: Int64
    let deletedAt: Date?
}

struct TemplateDTO: Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let brand: String
    let productLine: String
    let materialType: String
    let diameterMM: Double
    let densityGPerCM3: Double
    let nominalWeightMG: Int64
    let emptySpoolWeightMG: Int64?
    let createdAt: Date
    let updatedAt: Date
    let version: Int64
    let deletedAt: Date?
}

struct SlotDTO: Codable, Equatable, Sendable {
    let id: UUID
    let slotIndex: Int
    let spoolID: UUID?
    let source: String
    let externalRFID: String?
    let confidence: String
    let assignedAt: Date
    let updatedAt: Date
    let version: Int64
}

struct JobDTO: Codable, Equatable, Sendable {
    let id: UUID
    let printerID: UUID
    let externalJobKey: String
    let filename: String
    let status: String
    let startedAt: Date
    let endedAt: Date?
    let printDurationSeconds: Double
    let totalFilamentLengthMM: Double?
    let totalEstimatedWeightMG: Int64?
    let importState: String
    let colorMode: String?
    let updatedAt: Date
    let version: Int64
}

struct JobUsageDTO: Codable, Equatable, Sendable {
    let id: UUID
    let jobID: UUID
    let slotIndex: Int
    let spoolID: UUID?
    let filamentLengthMM: Double?
    let estimatedWeightMG: Int64?
    let confirmedWeightMG: Int64?
    let deductionState: String
    let createdAt: Date
    let updatedAt: Date
    let version: Int64
    let deletedAt: Date?
}

enum SyncMutation: Codable, Equatable, Sendable {
    case upsertSpool(SpoolDTO)
    case upsertTemplate(TemplateDTO)
    case upsertSlot(SlotDTO)
    case upsertJob(JobDTO)
    case upsertJobUsage(JobUsageDTO)
}

struct OperationDTO: Codable, Equatable, Sendable {
    let operationID: UUID
    let deviceID: UUID
    let kind: String
    let entityID: UUID
    let baseVersion: Int64
    let mutation: SyncMutation?
    let clientCreatedAt: Date
    let hubSequence: Int64?
}

struct SyncSnapshot: Codable, Equatable, Sendable {
    let spools: [SpoolDTO]
    let templates: [TemplateDTO]
    let slots: [SlotDTO]
    let jobs: [JobDTO]
    let usages: [JobUsageDTO]
    let latestHubSequence: Int64

    init(
        spools: [SpoolDTO],
        templates: [TemplateDTO],
        slots: [SlotDTO],
        jobs: [JobDTO],
        usages: [JobUsageDTO] = [],
        latestHubSequence: Int64
    ) {
        self.spools = spools
        self.templates = templates
        self.slots = slots
        self.jobs = jobs
        self.usages = usages
        self.latestHubSequence = latestHubSequence
    }

    private enum CodingKeys: String, CodingKey {
        case spools, templates, slots, jobs, usages, latestHubSequence
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spools = try container.decode([SpoolDTO].self, forKey: .spools)
        templates = try container.decode([TemplateDTO].self, forKey: .templates)
        slots = try container.decode([SlotDTO].self, forKey: .slots)
        jobs = try container.decode([JobDTO].self, forKey: .jobs)
        usages = try container.decodeIfPresent([JobUsageDTO].self, forKey: .usages) ?? []
        latestHubSequence = try container.decode(Int64.self, forKey: .latestHubSequence)
    }
}

enum SyncMessageKind: String, Codable, Sendable {
    case pairRequest
    case pairResponse
    case snapshotRequest
    case snapshot
    case pushOperations
    case pullChanges
    case changes
    case acknowledgment
    case protocolError
}

struct PairRequestDTO: Codable, Equatable, Sendable {
    let deviceID: UUID
    let deviceName: String
    let code: String?
    let trustedToken: String?
}

struct PairResponseDTO: Codable, Equatable, Sendable {
    let accepted: Bool
    let trustedToken: String?
    let message: String
}

struct PullChangesDTO: Codable, Equatable, Sendable {
    let afterSequence: Int64
}

struct AcknowledgmentDTO: Codable, Equatable, Sendable {
    let operationIDs: [UUID]
    let latestHubSequence: Int64
}

struct ChangesDTO: Codable, Equatable, Sendable {
    let operations: [OperationDTO]
    let latestHubSequence: Int64
}

extension JSONEncoder {
    static var sync: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var sync: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
