import Foundation

/// 根据打印机报告的耗材长度（mm）与文件名推断材质密度，估算克数（g）。
enum FilamentWeightEstimator {
    private static let orderedMaterialKeywords: [(keyword: String, material: MaterialType)] = [
        ("PLA-CF", .plaCF),
        ("PETG-CF", .petgCF),
        ("PPA-CF", .ppaCF),
        ("PETG", .petg),
        ("ABS", .abs),
        ("ASA", .asa),
        ("TPU", .tpu),
        ("PC", .pc),
        ("PA", .pa),
        ("PLA", .pla)
    ]

    static func inferMaterial(fromFilename filename: String) -> MaterialType {
        let uppercased = filename.uppercased()
        for entry in orderedMaterialKeywords where uppercased.contains(entry.keyword) {
            return entry.material
        }
        return .pla
    }

    static func estimatedGrams(
        lengthMM: Double,
        filename: String = "",
        diameterMM: Double = 1.75
    ) -> Decimal? {
        guard lengthMM > 0, diameterMM > 0 else { return nil }
        let radiusMM = diameterMM / 2.0
        let areaMM2 = Double.pi * radiusMM * radiusMM
        let volumeCM3 = (lengthMM * areaMM2) / 1_000.0
        let density = NSDecimalNumber(
            decimal: inferMaterial(fromFilename: filename).defaultDensityGPerCM3
        ).doubleValue
        let rawGrams = volumeCM3 * density
        guard rawGrams > 0 else { return nil }

        var value = Decimal(rawGrams)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 1, .plain)
        let minimum = Decimal(string: "0.1")!
        return rounded < minimum ? minimum : rounded
    }
}
