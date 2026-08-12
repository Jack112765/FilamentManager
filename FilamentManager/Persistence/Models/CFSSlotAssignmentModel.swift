import Foundation
import SwiftData

@Model
final class CFSSlotAssignmentModel {
    @Attribute(.unique) var id: UUID
    var cfsUnitIndex: Int
    var slotIndex: Int
    var spoolID: UUID?
    var sourceRaw: String
    var externalRFID: String?
    var confidenceRaw: String
    var assignedAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        slotIndex: Int,
        spoolID: UUID?,
        source: AssignmentSource = .manual,
        confidence: AssignmentConfidence = .confirmed
    ) {
        self.id = id
        cfsUnitIndex = 0
        self.slotIndex = slotIndex
        self.spoolID = spoolID
        sourceRaw = source.rawValue
        confidenceRaw = confidence.rawValue
        assignedAt = .now
        updatedAt = .now
        version = 1
    }

    var source: AssignmentSource {
        get { AssignmentSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }
    var confidence: AssignmentConfidence {
        get { AssignmentConfidence(rawValue: confidenceRaw) ?? .needsConfirmation }
        set { confidenceRaw = newValue.rawValue }
    }
}

