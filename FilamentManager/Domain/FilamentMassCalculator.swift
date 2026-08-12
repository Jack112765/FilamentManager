import Foundation

enum FilamentCalculationError: Error, Equatable, Sendable {
    case invalidLength
    case invalidDiameter
    case invalidDensity
}

enum FilamentMassCalculator {
    private static let pi = Decimal(string: "3.141592653589793238462643383279")!

    static func grams(
        lengthMM: Decimal,
        diameterMM: Decimal,
        densityGPerCM3: Decimal
    ) throws -> Decimal {
        guard lengthMM >= 0 else { throw FilamentCalculationError.invalidLength }
        guard diameterMM > 0 else { throw FilamentCalculationError.invalidDiameter }
        guard densityGPerCM3 > 0 else { throw FilamentCalculationError.invalidDensity }

        let radius = diameterMM / 2
        return pi * radius * radius * lengthMM / 1_000 * densityGPerCM3
    }
}

