import Foundation

struct SlotUsage: Codable, Equatable, Sendable {
    let slotIndex: Int
    let weightG: Decimal
}

struct PrintableJob: Codable, Equatable, Sendable {
    let status: PrintJobStatus
    let perSlotUsage: [SlotUsage]
    let totalWeightG: Decimal?
}

struct SlotBindingSnapshot: Codable, Equatable, Sendable {
    let slotIndex: Int
    let spoolID: UUID
    let remainingWeightG: Decimal
}

struct PlannedDeduction: Codable, Equatable, Sendable {
    let slotIndex: Int
    let spoolID: UUID
    let weightG: Decimal
}

enum PendingReason: Codable, Equatable, Sendable {
    case unsuccessfulJob
    case missingPerSlotUsage
    case invalidUsage
    case unboundSlot(Int)
    case insufficientInventory
}

enum DeductionPlan: Codable, Equatable, Sendable {
    case automatic([PlannedDeduction])
    case pending(reason: PendingReason)
}

enum PrintDeductionPlanner {
    static func plan(
        job: PrintableJob,
        slotBindings: [SlotBindingSnapshot]
    ) -> DeductionPlan {
        guard job.status == .complete else {
            return .pending(reason: .unsuccessfulJob)
        }
        guard !job.perSlotUsage.isEmpty else {
            return .pending(reason: .missingPerSlotUsage)
        }
        guard job.perSlotUsage.allSatisfy({ (0...3).contains($0.slotIndex) && $0.weightG >= 0 }) else {
            return .pending(reason: .invalidUsage)
        }

        let bindings = Dictionary(uniqueKeysWithValues: slotBindings.map { ($0.slotIndex, $0) })
        var deductions: [PlannedDeduction] = []
        var totalsBySpool: [UUID: Decimal] = [:]
        var balancesBySpool: [UUID: Decimal] = [:]

        for usage in job.perSlotUsage {
            guard let binding = bindings[usage.slotIndex] else {
                return .pending(reason: .unboundSlot(usage.slotIndex))
            }
            deductions.append(
                PlannedDeduction(
                    slotIndex: usage.slotIndex,
                    spoolID: binding.spoolID,
                    weightG: usage.weightG
                )
            )
            totalsBySpool[binding.spoolID, default: 0] += usage.weightG
            balancesBySpool[binding.spoolID] = binding.remainingWeightG
        }

        let hasInsufficientBalance = totalsBySpool.contains { spoolID, total in
            total > (balancesBySpool[spoolID] ?? 0)
        }
        guard !hasInsufficientBalance else {
            return .pending(reason: .insufficientInventory)
        }

        return .automatic(deductions)
    }
}

