import Foundation
import SwiftData

@Model
final class PrinterModel {
    @Attribute(.unique) var id: UUID
    var displayName: String
    var model: String
    var host: String
    var port: Int
    var lastSeenAt: Date?
    var connectionStateRaw: String
    var keychainReference: String?
    var createdAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        displayName: String = "K2 Combo",
        host: String = "",
        port: Int = 4408
    ) {
        self.id = id
        self.displayName = displayName
        model = "K2"
        self.host = host
        self.port = port
        connectionStateRaw = "offline"
        createdAt = .now
        updatedAt = .now
        version = 1
    }
}

