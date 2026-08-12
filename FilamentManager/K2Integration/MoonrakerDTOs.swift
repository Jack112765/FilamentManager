import Foundation

enum MoonrakerJobState: Equatable, Sendable {
    case standby
    case printing
    case paused
    case complete
    case error
    case cancelled
    case unknown

    var domainStatus: PrintJobStatus {
        switch self {
        case .printing, .paused: .printing
        case .complete: .complete
        case .error: .error
        case .cancelled: .cancelled
        case .standby, .unknown: .unknown
        }
    }
}

extension MoonrakerJobState: Codable {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = MoonrakerJobState(rawValue: raw)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    private init(rawValue: String) {
        switch rawValue.lowercased() {
        case "standby": self = .standby
        case "printing": self = .printing
        case "paused": self = .paused
        case "complete": self = .complete
        case "error": self = .error
        case "cancelled", "canceled": self = .cancelled
        default: self = .unknown
        }
    }

    private var rawValue: String {
        switch self {
        case .standby: "standby"
        case .printing: "printing"
        case .paused: "paused"
        case .complete: "complete"
        case .error: "error"
        case .cancelled: "cancelled"
        case .unknown: "unknown"
        }
    }
}

struct MoonrakerPrintStats: Codable, Equatable, Sendable {
    let filename: String
    let totalDuration: Double
    let printDuration: Double
    let filamentUsedMM: Double
    let state: MoonrakerJobState
    let message: String

    enum CodingKeys: String, CodingKey {
        case filename
        case totalDuration = "total_duration"
        case printDuration = "print_duration"
        case filamentUsedMM = "filament_used"
        case state
        case message
    }
}

struct MoonrakerVirtualSDCard: Codable, Equatable, Sendable {
    let progress: Double
    let isActive: Bool

    enum CodingKeys: String, CodingKey {
        case progress
        case isActive = "is_active"
    }
}

struct MoonrakerStatusPayload: Codable, Equatable, Sendable {
    let printStats: MoonrakerPrintStats?
    let virtualSDCard: MoonrakerVirtualSDCard?

    enum CodingKeys: String, CodingKey {
        case printStats = "print_stats"
        case virtualSDCard = "virtual_sdcard"
    }
}

struct MoonrakerObjectQueryResponse: Codable, Equatable, Sendable {
    struct Result: Codable, Equatable, Sendable {
        let eventtime: Double
        let status: MoonrakerStatusPayload
    }

    let result: Result
}

struct MoonrakerPrinterInfoResponse: Codable, Sendable {
    struct Result: Codable, Sendable {
        let state: String
        let stateMessage: String?

        enum CodingKeys: String, CodingKey {
            case state
            case stateMessage = "state_message"
        }
    }
    let result: Result
}

struct MoonrakerObjectListResponse: Codable, Sendable {
    struct Result: Codable, Sendable {
        let objects: [String]
    }
    let result: Result
}

struct MoonrakerRPCResponse<Result: Decodable & Sendable>: Decodable, Sendable {
    let jsonrpc: String?
    let id: Int?
    let result: Result
}

struct MoonrakerSubscriptionResult: Codable, Sendable {
    let eventtime: Double?
    let status: MoonrakerStatusPayload
}

struct MoonrakerNotification: Codable, Sendable {
    let jsonrpc: String?
    let method: String
    let params: [MoonrakerStatusPayload]?
}

extension MoonrakerStatusPayload {
    func snapshot(receivedAt: Date = .now) -> PrinterSnapshot {
        PrinterSnapshot(
            filename: printStats?.filename ?? "",
            status: printStats?.state.domainStatus ?? .unknown,
            totalDurationSeconds: printStats?.totalDuration ?? 0,
            printDurationSeconds: printStats?.printDuration ?? 0,
            filamentUsedMM: printStats.map { Decimal($0.filamentUsedMM) },
            progress: virtualSDCard?.progress,
            receivedAt: receivedAt,
            verifiedPerSlotUsage: []
        )
    }
}

