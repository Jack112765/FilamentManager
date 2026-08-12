import Foundation

enum WeightStorageError: Error, Equatable {
    case negative
    case overflow
}

enum WeightStorage {
    static func milligrams(from grams: Decimal, allowNegative: Bool = false) throws -> Int64 {
        guard allowNegative || grams >= 0 else { throw WeightStorageError.negative }
        var value = grams * 1_000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 0, .plain)
        let number = NSDecimalNumber(decimal: rounded)
        guard number != .notANumber,
              number.compare(NSDecimalNumber(value: Int64.max)) != .orderedDescending,
              number.compare(NSDecimalNumber(value: Int64.min)) != .orderedAscending
        else {
            throw WeightStorageError.overflow
        }
        return number.int64Value
    }

    static func grams(from milligrams: Int64) -> Decimal {
        Decimal(milligrams) / 1_000
    }
}

