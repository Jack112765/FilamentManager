import Foundation

enum CalibrationValidation: Equatable, Sendable {
    case valid
    case warningAboveNominal
    case invalidNegative
    case invalidNominal
}

enum InventoryRuleError: Error, Equatable, Sendable {
    case negativeNetWeight
    case invalidEmptySpoolWeight
}

enum InventoryRules {
    static func validateCalibration(
        netWeightG: Decimal,
        nominalWeightG: Decimal
    ) -> CalibrationValidation {
        guard nominalWeightG > 0 else { return .invalidNominal }
        guard netWeightG >= 0 else { return .invalidNegative }
        return netWeightG > nominalWeightG ? .warningAboveNominal : .valid
    }

    static func netFilamentWeight(
        measuredTotalWeightG: Decimal,
        emptySpoolWeightG: Decimal
    ) throws -> Decimal {
        guard emptySpoolWeightG >= 0 else {
            throw InventoryRuleError.invalidEmptySpoolWeight
        }
        let net = measuredTotalWeightG - emptySpoolWeightG
        guard net >= 0 else { throw InventoryRuleError.negativeNetWeight }
        return net
    }
}

