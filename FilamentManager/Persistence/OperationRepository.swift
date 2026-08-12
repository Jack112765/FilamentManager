import Foundation
import SwiftData

@MainActor
final class OperationRepository {
    private let context: ModelContext
    let deviceID: UUID

    init(context: ModelContext, deviceID: UUID = DeviceIdentity.current) {
        self.context = context
        self.deviceID = deviceID
    }

    func operation(id: UUID) throws -> InventoryOperationModel? {
        try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .first { $0.operationID == id }
    }

    func pendingOperations() throws -> [InventoryOperationModel] {
        try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .filter { $0.hubSequence == nil && $0.acknowledgedAt == nil }
            .sorted { $0.clientCreatedAt < $1.clientCreatedAt }
    }

    func changes(after sequence: Int64) throws -> [InventoryOperationModel] {
        try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .filter { ($0.hubSequence ?? 0) > sequence }
            .sorted { ($0.hubSequence ?? 0) < ($1.hubSequence ?? 0) }
    }

    func nextHubSequence() throws -> Int64 {
        let maximum = try context.fetch(FetchDescriptor<InventoryOperationModel>())
            .compactMap(\.hubSequence)
            .max() ?? 0
        return maximum + 1
    }

    func acknowledge(ids: Set<UUID>, at date: Date = .now) throws {
        for operation in try context.fetch(FetchDescriptor<InventoryOperationModel>())
            where ids.contains(operation.operationID) {
            operation.acknowledgedAt = date
        }
        try context.save()
    }
}

enum DeviceIdentity {
    private static let key = "filament-manager-device-id"

    static var current: UUID {
        if let value = UserDefaults.standard.string(forKey: key),
           let id = UUID(uuidString: value) {
            return id
        }
        let id = UUID()
        UserDefaults.standard.set(id.uuidString, forKey: key)
        return id
    }
}

