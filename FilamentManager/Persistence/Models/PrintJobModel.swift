import Foundation
import SwiftData

@Model
final class PrintJobModel {
    @Attribute(.unique) var id: UUID
    var printerID: UUID
    @Attribute(.unique) var externalJobKey: String
    var filename: String
    var statusRaw: String
    var startedAt: Date
    var endedAt: Date?
    var printDurationSeconds: Double
    var totalFilamentLengthMM: Double?
    var totalEstimatedWeightMG: Int64?
    var importStateRaw: String
    var colorModeRaw: String?
    var createdAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(id: UUID = UUID(), draft: PrintJobDraft, now: Date = .now) throws {
        self.id = id
        printerID = draft.printerID
        externalJobKey = draft.externalJobKey
        filename = draft.filename
        statusRaw = draft.status.rawValue
        startedAt = draft.startedAt
        endedAt = draft.endedAt
        printDurationSeconds = draft.printDurationSeconds
        totalFilamentLengthMM = draft.totalFilamentLengthMM.map {
            NSDecimalNumber(decimal: $0).doubleValue
        }
        totalEstimatedWeightMG = try draft.totalEstimatedWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        importStateRaw = draft.importState.rawValue
        colorModeRaw = draft.colorMode.rawValue
        createdAt = now
        updatedAt = now
        version = 1
    }

    var status: PrintJobStatus {
        get { PrintJobStatus(rawValue: statusRaw) ?? .unknown }
        set { statusRaw = newValue.rawValue }
    }
    var importState: ImportState {
        get { ImportState(rawValue: importStateRaw) ?? .pendingConfirmation }
        set { importStateRaw = newValue.rawValue }
    }
    var colorMode: PrintColorMode {
        get { colorModeRaw.flatMap(PrintColorMode.init(rawValue:)) ?? .single }
        set { colorModeRaw = newValue.rawValue }
    }
    var totalEstimatedWeightG: Decimal? {
        totalEstimatedWeightMG.map { WeightStorage.grams(from: $0) }
    }
}

struct PrintJobDraft: Equatable, Sendable {
    var printerID: UUID
    var externalJobKey: String
    var filename: String
    var status: PrintJobStatus
    var startedAt: Date
    var endedAt: Date?
    var printDurationSeconds: Double
    var totalFilamentLengthMM: Decimal?
    var totalEstimatedWeightG: Decimal?
    var importState: ImportState
    var colorMode: PrintColorMode = .single
}
