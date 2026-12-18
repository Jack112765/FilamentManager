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

    @Test("数值格式化不含千位分隔符且正确解析小数与千位分组")
    func decimalFormattingAvoidsGroupingAndPreservesScale() {
        #expect(DecimalFormatting.plainString(1_000) == "1000")
        #expect(DecimalFormatting.plainString(Decimal(string: "438.25")!) == "438.25")
        #expect(DecimalFormatting.plainDoubleString(1_000.0) == "1000")

        let enUS = Locale(identifier: "en_US")
        let zhCN = Locale(identifier: "zh_CN")
        let deDE = Locale(identifier: "de_DE")
        let posix = Locale(identifier: "en_US_POSIX")
        let allLocales = [enUS, zhCN, deDE, posix]

        // 单逗号 3 位千位分组：非逗号小数 Locale 解析为千位，de_DE 保留小数逗号语义
        for locale in [enUS, zhCN, posix] {
            #expect(DecimalFormatting.parseInput("1,000", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("-1,000", locale: locale) == -1_000)
        }
        #expect(DecimalFormatting.parseInput("1,000", locale: deDE) == 1)

        // 首位为 0 的单逗号输入在所有 Locale 下都必须解析为小数
        for locale in allLocales {
            #expect(DecimalFormatting.parseInput("0,125", locale: locale) == Decimal(string: "0.125"))
            #expect(DecimalFormatting.parseInput("12,5", locale: locale) == Decimal(string: "12.5"))
            #expect(DecimalFormatting.parseInput("1,23", locale: locale) == Decimal(string: "1.23"))
            #expect(DecimalFormatting.parseInput("1,234.5", locale: locale) == Decimal(string: "1234.5"))
            #expect(DecimalFormatting.parseInput("1,000.00", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("1,000,000", locale: locale) == 1_000_000)
            #expect(DecimalFormatting.parseInput("1.234,5", locale: locale) == Decimal(string: "1234.5"))
            #expect(DecimalFormatting.parseInput(" 1000 ", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("1 000", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("1\u{00A0}000", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("1\u{202F}000", locale: locale) == 1_000)
            #expect(DecimalFormatting.parseInput("-10", locale: locale) == -10)

            // 非法格式及 Foundation 前缀截断陷阱全部返回 nil
            #expect(DecimalFormatting.parseInput("1.2.3", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("1.234.5", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("1,23,456", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("1,,000", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("   ", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("abc", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("100g", locale: locale) == nil)
            #expect(DecimalFormatting.parseInput("1,", locale: locale) == nil)
        }
    }

    @Test("按耗材长度和文件名推断材质密度估算克数")
    func estimatesGramsFromLengthAndFilename() {
        let pla = FilamentWeightEstimator.estimatedGrams(
            lengthMM: 3_250.34,
            filename: "结构07.stl_PLA_40m48s.gcode"
        )
        #expect(pla == Decimal(string: "9.7"))

        let petg = FilamentWeightEstimator.estimatedGrams(
            lengthMM: 1_000,
            filename: "bracket_PETG_30m.gcode"
        )
        #expect(petg == Decimal(string: "3.1"))
        #expect(FilamentWeightEstimator.estimatedGrams(lengthMM: 0, filename: "a.gcode") == nil)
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
