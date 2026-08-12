import Foundation
import SwiftData

@Model
final class FilamentSpoolModel {
    @Attribute(.unique) var id: UUID
    var brand: String
    var productLine: String
    var materialTypeRaw: String
    var colorName: String
    var colorHex: String
    var diameterMM: Double
    var densityGPerCM3: Double
    var nominalWeightMG: Int64
    var remainingWeightMG: Int64
    var emptySpoolWeightMG: Int64?
    var lotNumber: String
    var notes: String
    var statusRaw: String
    var createdAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(
        id: UUID = UUID(),
        draft: SpoolDraft,
        now: Date = .now
    ) throws {
        self.id = id
        brand = draft.brand.trimmingCharacters(in: .whitespacesAndNewlines)
        productLine = draft.productLine.trimmingCharacters(in: .whitespacesAndNewlines)
        materialTypeRaw = draft.materialType.rawValue
        colorName = draft.colorName.trimmingCharacters(in: .whitespacesAndNewlines)
        colorHex = draft.colorHex
        diameterMM = NSDecimalNumber(decimal: draft.diameterMM).doubleValue
        densityGPerCM3 = NSDecimalNumber(decimal: draft.densityGPerCM3).doubleValue
        nominalWeightMG = try WeightStorage.milligrams(from: draft.nominalNetWeightG)
        remainingWeightMG = try WeightStorage.milligrams(from: draft.remainingWeightG)
        emptySpoolWeightMG = try draft.emptySpoolWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        lotNumber = draft.lotNumber
        notes = draft.notes
        statusRaw = draft.status.rawValue
        createdAt = now
        updatedAt = now
        version = 1
        deletedAt = nil
    }

    var materialType: MaterialType { MaterialType(rawValue: materialTypeRaw) }
    var status: SpoolStatus {
        get { SpoolStatus(rawValue: statusRaw) ?? .open }
        set { statusRaw = newValue.rawValue }
    }
    var nominalNetWeightG: Decimal { WeightStorage.grams(from: nominalWeightMG) }
    var remainingWeightG: Decimal {
        get { WeightStorage.grams(from: remainingWeightMG) }
        set { remainingWeightMG = (try? WeightStorage.milligrams(from: newValue)) ?? 0 }
    }
    var emptySpoolWeightG: Decimal? {
        emptySpoolWeightMG.map { WeightStorage.grams(from: $0) }
    }
}

struct SpoolDraft: Equatable, Sendable {
    var brand: String
    var productLine: String
    var materialType: MaterialType
    var colorName: String
    var colorHex: String
    var diameterMM: Decimal
    var densityGPerCM3: Decimal
    var nominalNetWeightG: Decimal
    var remainingWeightG: Decimal
    var emptySpoolWeightG: Decimal?
    var lotNumber: String
    var notes: String
    var status: SpoolStatus = .open

    var isValid: Bool {
        !brand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !colorName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && diameterMM > 0
            && densityGPerCM3 > 0
            && nominalNetWeightG > 0
            && remainingWeightG >= 0
    }
}

struct SpoolPatch: Sendable {
    var brand: String?
    var productLine: String?
    var materialType: MaterialType?
    var colorName: String?
    var colorHex: String?
    var notes: String?
    var lotNumber: String?
    var status: SpoolStatus?
}
