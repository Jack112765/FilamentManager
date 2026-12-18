import Foundation

struct PrinterCapabilities: Codable, Equatable, Sendable {
    let state: String
    let availableObjects: Set<String>
    let hostname: String?

    init(state: String, availableObjects: Set<String>, hostname: String? = nil) {
        self.state = state
        self.availableObjects = availableObjects
        self.hostname = hostname
    }
}

struct CFSBoxTelemetry: Codable, Equatable, Sendable {
    let isConnected: Bool
    let temperatureCelsius: Int?
    let humidityPercent: Int?
    let firmwareVersion: String?
    let slots: [ExternalCFSSlot]
}

enum CFSAvailability: Codable, Equatable, Sendable {
    case unsupported
    case disconnected
    case verified(CFSBoxTelemetry)
}

struct ExternalCFSSlot: Codable, Equatable, Sendable, Identifiable {
    let slotIndex: Int
    let isPresent: Bool
    let material: String?
    let colorHex: String?
    let vendor: String?
    let rfid: String?

    var id: Int { slotIndex }
    var name: String { "A\(slotIndex + 1)" }

    init(
        slotIndex: Int,
        isPresent: Bool = true,
        material: String? = nil,
        colorHex: String? = nil,
        vendor: String? = nil,
        rfid: String? = nil
    ) {
        self.slotIndex = slotIndex
        self.isPresent = isPresent
        self.material = material
        self.colorHex = colorHex
        self.vendor = vendor
        self.rfid = rfid
    }
}

protocol CFSStatusProviding: Sendable {
    func currentSlots() async throws -> CFSAvailability
}

protocol K2PrinterServiceProtocol: CFSStatusProviding, Sendable {
    func verifyConnection() async throws -> PrinterCapabilities
    func recentHistoryJobs(limit: Int) async throws -> [MoonrakerHistoryJobDTO]
}

extension K2PrinterServiceProtocol {
    func recentHistoryJobs(limit: Int = 20) async throws -> [MoonrakerHistoryJobDTO] {
        try await recentHistoryJobs(limit: limit)
    }
}

/// 统一识别异步任务取消（覆盖 Swift CancellationError、URLSession 的 URLError.cancelled 及任务取消态）。
enum AsyncCancellation {
    static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if (error as? URLError)?.code == .cancelled { return true }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return true
        }
        return Task.isCancelled
    }
}
