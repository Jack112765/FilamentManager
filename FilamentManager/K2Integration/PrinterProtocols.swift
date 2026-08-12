import Foundation

struct PrinterCapabilities: Codable, Equatable, Sendable {
    let state: String
    let availableObjects: Set<String>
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

protocol CFSStatusProviding: Sendable {
    func currentSlots() async throws -> CFSAvailability
}
