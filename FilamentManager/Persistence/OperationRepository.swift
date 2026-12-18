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
        var descriptor = FetchDescriptor<InventoryOperationModel>(
            predicate: #Predicate { $0.operationID == id }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    func pendingOperations() throws -> [InventoryOperationModel] {
        let descriptor = FetchDescriptor<InventoryOperationModel>(
            predicate: #Predicate { $0.hubSequence == nil && $0.acknowledgedAt == nil },
            sortBy: [SortDescriptor(\.clientCreatedAt, order: .forward)]
        )
        return try context.fetch(descriptor)
    }

    func changes(after sequence: Int64) throws -> [InventoryOperationModel] {
        let descriptor = FetchDescriptor<InventoryOperationModel>(
            predicate: #Predicate { $0.hubSequence != nil },
            sortBy: [SortDescriptor(\.hubSequence, order: .forward)]
        )
        return try context.fetch(descriptor)
            .filter { ($0.hubSequence ?? 0) > sequence }
    }

    func nextHubSequence() throws -> Int64 {
        var descriptor = FetchDescriptor<InventoryOperationModel>(
            predicate: #Predicate { $0.hubSequence != nil },
            sortBy: [SortDescriptor(\.hubSequence, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        let maximum = try context.fetch(descriptor).first?.hubSequence ?? 0
        return maximum + 1
    }

    func acknowledge(ids: Set<UUID>, at date: Date = .now) throws {
        guard !ids.isEmpty else { return }
        let descriptor = FetchDescriptor<InventoryOperationModel>(
            predicate: #Predicate { $0.acknowledgedAt == nil }
        )
        for operation in try context.fetch(descriptor) where ids.contains(operation.operationID) {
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

