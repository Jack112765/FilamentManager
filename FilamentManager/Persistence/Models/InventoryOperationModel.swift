import Foundation
import SwiftData

@Model
final class InventoryOperationModel {
    @Attribute(.unique) var operationID: UUID
    var deviceID: UUID
    var kindRaw: String
    var entityID: UUID
    var baseVersion: Int64
    var payload: Data
    var clientCreatedAt: Date
    var hubSequence: Int64?
    var acknowledgedAt: Date?

    init(
        operationID: UUID,
        deviceID: UUID,
        kind: InventoryOperationKind,
        entityID: UUID,
        baseVersion: Int64,
        payload: Data = Data(),
        clientCreatedAt: Date = .now,
        hubSequence: Int64? = nil
    ) {
        self.operationID = operationID
        self.deviceID = deviceID
        kindRaw = kind.rawValue
        self.entityID = entityID
        self.baseVersion = baseVersion
        self.payload = payload
        self.clientCreatedAt = clientCreatedAt
        self.hubSequence = hubSequence
    }

    var kind: InventoryOperationKind {
        InventoryOperationKind(rawValue: kindRaw) ?? .edit
    }
}

