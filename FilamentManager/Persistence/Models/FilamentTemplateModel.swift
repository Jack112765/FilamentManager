import Foundation
import SwiftData

@Model
final class FilamentTemplateModel {
    @Attribute(.unique) var id: UUID
    var name: String
    var brand: String
    var productLine: String
    var materialTypeRaw: String
    var diameterMM: Double
    var densityGPerCM3: Double
    var nominalWeightMG: Int64
    var emptySpoolWeightMG: Int64?
    var createdAt: Date
    var updatedAt: Date
    var version: Int64
    var deletedAt: Date?

    init(id: UUID = UUID(), draft: TemplateDraft, now: Date = .now) throws {
        self.id = id
        name = draft.name
        brand = draft.brand
        productLine = draft.productLine
        materialTypeRaw = draft.materialType.rawValue
        diameterMM = NSDecimalNumber(decimal: draft.diameterMM).doubleValue
        densityGPerCM3 = NSDecimalNumber(decimal: draft.densityGPerCM3).doubleValue
        nominalWeightMG = try WeightStorage.milligrams(from: draft.nominalNetWeightG)
        emptySpoolWeightMG = try draft.emptySpoolWeightG.map {
            try WeightStorage.milligrams(from: $0)
        }
        createdAt = now
        updatedAt = now
        version = 1
        deletedAt = nil
    }

    var materialType: MaterialType { MaterialType(rawValue: materialTypeRaw) }
    var nominalNetWeightG: Decimal { WeightStorage.grams(from: nominalWeightMG) }
    var emptySpoolWeightG: Decimal? {
        emptySpoolWeightMG.map { WeightStorage.grams(from: $0) }
    }
}

struct TemplateDraft: Equatable, Sendable {
    var name: String
    var brand: String
    var productLine: String
    var materialType: MaterialType
    var diameterMM: Decimal
    var densityGPerCM3: Decimal
    var nominalNetWeightG: Decimal
    var emptySpoolWeightG: Decimal?
}
