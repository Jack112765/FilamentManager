import Foundation

struct FilamentAllocation: Equatable, Sendable {
    let slotIndex: Int
    let spoolID: UUID
    let weightG: Decimal
}

enum FilamentAllocationValidationError: Error, LocalizedError, Equatable {
    case invalidAllocationCount
    case invalidSlotIndex
    case duplicateSpool
    case invalidWeight

    var errorDescription: String? {
        switch self {
        case .invalidAllocationCount:
            "单色打印需要 1 卷耗材，多色打印需要 1–16 卷耗材。"
        case .invalidSlotIndex:
            "耗材分配顺序无效。"
        case .duplicateSpool:
            "同一打印任务不能重复选择同一卷耗材。"
        case .invalidWeight:
            "每卷耗材用量必须大于 0 克。"
        }
    }
}

enum FilamentAllocationValidator {
    @discardableResult
    static func validate(
        mode: PrintColorMode,
        allocations: [FilamentAllocation]
    ) throws -> [FilamentAllocation] {
        let validCount = switch mode {
        case .single: allocations.count == 1
        case .multi: (1...16).contains(allocations.count)
        }
        guard validCount else {
            throw FilamentAllocationValidationError.invalidAllocationCount
        }
        guard allocations.allSatisfy({ (0...15).contains($0.slotIndex) }) else {
            throw FilamentAllocationValidationError.invalidSlotIndex
        }
        guard Set(allocations.map(\.slotIndex)).count == allocations.count else {
            throw FilamentAllocationValidationError.invalidSlotIndex
        }
        guard Set(allocations.map(\.spoolID)).count == allocations.count else {
            throw FilamentAllocationValidationError.duplicateSpool
        }
        guard allocations.allSatisfy({ $0.weightG > 0 }) else {
            throw FilamentAllocationValidationError.invalidWeight
        }
        return allocations
    }
}
