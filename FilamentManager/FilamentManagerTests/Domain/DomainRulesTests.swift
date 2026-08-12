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
