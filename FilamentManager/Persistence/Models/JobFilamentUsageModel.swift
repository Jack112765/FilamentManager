import Foundation
import SwiftData

@Model
final class JobFilamentUsageModel {
    @Attribute(.unique) var id: UUID
    var jobID: UUID
    var slotIndex: Int
    var spoolID: UUID?
    var filamentLengthMM: Double?
    var estimatedWeightMG: Int64?
    var confirmedWeightMG: Int64?
    var deductionStateRaw: String
    var createdAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        jobID: UUID,
        slotIndex: Int,
        spoolID: UUID?,
        estimatedWeightG: Decimal?,
        state: DeductionState
    ) throws {
        self.id = id
        self.jobID = jobID
        self.slotIndex = slotIndex
        self.spoolID = spoolID
        estimatedWeightMG = try estimatedWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        deductionStateRaw = state.rawValue
        createdAt = .now
        updatedAt = .now
        version = 1
    }

    var estimatedWeightG: Decimal? {
        estimatedWeightMG.map { WeightStorage.grams(from: $0) }
    }
    var confirmedWeightG: Decimal? {
        confirmedWeightMG.map { WeightStorage.grams(from: $0) }
    }
    var deductionState: DeductionState {
        get { DeductionState(rawValue: deductionStateRaw) ?? .pending }
        set { deductionStateRaw = newValue.rawValue }
    }
}
