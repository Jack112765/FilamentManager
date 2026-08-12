import Foundation

struct PrinterCapabilities: Codable, Equatable, Sendable {
    let state: String
    let availableObjects: Set<String>

    var supportsStandardJobStatus: Bool {
        availableObjects.contains("print_stats")
    }
}

struct PrinterSnapshot: Codable, Equatable, Sendable {
    let filename: String
    let status: PrintJobStatus
    let totalDurationSeconds: Double
    let printDurationSeconds: Double
    let filamentUsedMM: Decimal?
    let progress: Double?
    let receivedAt: Date
    let verifiedPerSlotUsage: [SlotUsage]

    static let idle = PrinterSnapshot(
        filename: "",
        status: .unknown,
        totalDurationSeconds: 0,
        printDurationSeconds: 0,
        filamentUsedMM: nil,
        progress: nil,
        receivedAt: .now,
        verifiedPerSlotUsage: []
    )
}

enum CFSAvailability: Codable, Equatable, Sendable {
    case unsupported
    case verified([ExternalCFSSlot])
}

struct ExternalCFSSlot: Codable, Equatable, Sendable {
    let slotIndex: Int
    let material: String?
    let colorHex: String?
    let rfid: String?
}

protocol PrinterStatusProviding: Sendable {
    func verifyConnection() async throws -> PrinterCapabilities
    func statusUpdates() async -> AsyncThrowingStream<PrinterSnapshot, Error>
}

protocol CFSStatusProviding: Sendable {
    func currentSlots() async throws -> CFSAvailability
}

