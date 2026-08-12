import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("耗材领域规则")
struct DomainRulesTests {
    @Test("1 米 1.75 mm PLA 约重 2.98 克")
    func convertsLengthToMass() throws {
        let grams = try FilamentMassCalculator.grams(
            lengthMM: 1_000,
            diameterMM: 1.75,
            densityGPerCM3: 1.24
        )

        #expect(abs(decimalDouble(grams) - 2.982) < 0.001)
    }

    @Test("拒绝负长度")
    func rejectsNegativeLength() {
        #expect(throws: FilamentCalculationError.invalidLength) {
            try FilamentMassCalculator.grams(
                lengthMM: -1,
                diameterMM: 1.75,
                densityGPerCM3: 1.24
            )
        }
    }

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

    @Test("完整任务有可信分槽用量时生成自动扣减")
    func plansAutomaticPerSlotDeduction() {
        let spoolA = UUID()
        let spoolB = UUID()
        let job = PrintableJob(
            status: .complete,
            perSlotUsage: [
                SlotUsage(slotIndex: 0, weightG: 12.5),
                SlotUsage(slotIndex: 1, weightG: 4.25)
            ],
            totalWeightG: 16.75
        )

        let result = PrintDeductionPlanner.plan(
            job: job,
            slotBindings: [
                SlotBindingSnapshot(slotIndex: 0, spoolID: spoolA, remainingWeightG: 500),
                SlotBindingSnapshot(slotIndex: 1, spoolID: spoolB, remainingWeightG: 100)
            ]
        )

        #expect(result == .automatic([
            PlannedDeduction(slotIndex: 0, spoolID: spoolA, weightG: 12.5),
            PlannedDeduction(slotIndex: 1, spoolID: spoolB, weightG: 4.25)
        ]))
    }

    @Test("只有总用量时不平均分配")
    func totalOnlyUsageNeedsConfirmation() {
        let result = PrintDeductionPlanner.plan(
            job: PrintableJob(status: .complete, perSlotUsage: [], totalWeightG: 15),
            slotBindings: []
        )
        #expect(result == .pending(reason: .missingPerSlotUsage))
    }

    @Test(
        "失败、缺少绑定和库存不足都需要确认",
        arguments: [
            (PrintableJob(status: .error, perSlotUsage: [], totalWeightG: nil), [SlotBindingSnapshot](), PendingReason.unsuccessfulJob),
            (PrintableJob(status: .complete, perSlotUsage: [SlotUsage(slotIndex: 0, weightG: 1)], totalWeightG: 1), [], .unboundSlot(0)),
            (
                PrintableJob(status: .complete, perSlotUsage: [SlotUsage(slotIndex: 0, weightG: 20)], totalWeightG: 20),
                [SlotBindingSnapshot(slotIndex: 0, spoolID: UUID(), remainingWeightG: 10)],
                .insufficientInventory
            )
        ]
    )
    func unsafeJobsNeedConfirmation(
        job: PrintableJob,
        bindings: [SlotBindingSnapshot],
        reason: PendingReason
    ) {
        #expect(PrintDeductionPlanner.plan(job: job, slotBindings: bindings) == .pending(reason: reason))
    }

    private func decimalDouble(_ value: Decimal) -> Double {
        NSDecimalNumber(decimal: value).doubleValue
    }
}
