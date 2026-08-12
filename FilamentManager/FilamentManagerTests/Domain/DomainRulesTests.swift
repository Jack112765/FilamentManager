import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("耗材领域规则")
struct DomainRulesTests {
    @Test("总称重可以减去空卷重量")
    func subtractsEmptySpoolWeight() throws {
        let net = try InventoryRules.netFilamentWeight(
            measuredTotalWeightG: 438.5,
            emptySpoolWeightG: 238.5
        )
        #expect(net == 200)
    }

    @Test("高于标称重量返回警告")
    func warnsAboveNominalWeight() {
        #expect(
            InventoryRules.validateCalibration(netWeightG: 1_010, nominalWeightG: 1_000)
                == .warningAboveNominal
        )
    }

}

@Suite("打印任务耗材分配规则")
struct FilamentAllocationTests {
    @Test("单色打印必须且只能分配一卷")
    func singleColorRequiresExactlyOneSpool() throws {
        let first = allocation(slot: 0, spool: UUID(), grams: 12)
        let second = allocation(slot: 1, spool: UUID(), grams: 8)

        #expect(throws: FilamentAllocationValidationError.invalidAllocationCount) {
            try FilamentAllocationValidator.validate(mode: .single, allocations: [])
        }
        #expect(try FilamentAllocationValidator.validate(mode: .single, allocations: [first]) == [first])
        #expect(throws: FilamentAllocationValidationError.invalidAllocationCount) {
            try FilamentAllocationValidator.validate(mode: .single, allocations: [first, second])
        }
    }

    @Test("多色打印接受一至十六卷并拒绝第十七卷")
    func multiColorAllowsOneThroughSixteenSpools() throws {
        let sixteen = (0..<16).map {
            allocation(slot: $0, spool: UUID(), grams: Decimal($0 + 1))
        }

        #expect(try FilamentAllocationValidator.validate(mode: .multi, allocations: [sixteen[0]]).count == 1)
        #expect(try FilamentAllocationValidator.validate(mode: .multi, allocations: sixteen).count == 16)
        #expect(throws: FilamentAllocationValidationError.invalidAllocationCount) {
            try FilamentAllocationValidator.validate(
                mode: .multi,
                allocations: sixteen + [allocation(slot: 16, spool: UUID(), grams: 1)]
            )
        }
    }

    @Test("拒绝重复耗材卷和非正用量")
    func rejectsDuplicateSpoolsAndNonPositiveWeights() {
        let spoolID = UUID()

        #expect(throws: FilamentAllocationValidationError.duplicateSpool) {
            try FilamentAllocationValidator.validate(
                mode: .multi,
                allocations: [
                    allocation(slot: 0, spool: spoolID, grams: 10),
                    allocation(slot: 1, spool: spoolID, grams: 5)
                ]
            )
        }
        #expect(throws: FilamentAllocationValidationError.invalidWeight) {
            try FilamentAllocationValidator.validate(
                mode: .single,
                allocations: [allocation(slot: 0, spool: spoolID, grams: 0)]
            )
        }
        #expect(throws: FilamentAllocationValidationError.invalidWeight) {
            try FilamentAllocationValidator.validate(
                mode: .single,
                allocations: [allocation(slot: 0, spool: spoolID, grams: -1)]
            )
        }
    }

    @Test("OCR 总量不是分配有效性的条件")
    func ocrTotalDoesNotConstrainAllocations() throws {
        let allocations = [
            allocation(slot: 0, spool: UUID(), grams: 8),
            allocation(slot: 1, spool: UUID(), grams: 7)
        ]

        #expect(try FilamentAllocationValidator.validate(mode: .multi, allocations: allocations) == allocations)
    }

    private func allocation(slot: Int, spool: UUID, grams: Decimal) -> FilamentAllocation {
        FilamentAllocation(slotIndex: slot, spoolID: spool, weightG: grams)
    }
}
