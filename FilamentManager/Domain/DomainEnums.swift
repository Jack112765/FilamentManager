import Foundation

enum SpoolStatus: String, Codable, CaseIterable, Sendable {
    case sealed
    case open
    case inUse
    case empty
    case archived

    var displayName: String {
        switch self {
        case .sealed: "未拆封"
        case .open: "已拆封"
        case .inUse: "使用中"
        case .empty: "已耗尽"
        case .archived: "已归档"
        }
    }
}

enum PrintJobStatus: String, Codable, CaseIterable, Sendable {
    case printing
    case complete
    case cancelled
    case error
    case unknown
}

enum PrintColorMode: String, Codable, CaseIterable, Sendable {
    case single
    case multi
}

enum ImportState: String, Codable, Sendable {
    case automatic
    case pendingConfirmation
    case confirmed
}

enum DeductionState: String, Codable, Sendable {
    case pending
    case applied
    case rejected
}

enum AssignmentSource: String, Codable, Sendable {
    case manual
    case rfidSuggestion
}

enum AssignmentConfidence: String, Codable, Sendable {
    case confirmed
    case needsConfirmation
}

enum InventoryOperationKind: String, Codable, Sendable {
    case create
    case edit
    case printDeduction
    case calibration
    case archive
    case slotAssignment
}
