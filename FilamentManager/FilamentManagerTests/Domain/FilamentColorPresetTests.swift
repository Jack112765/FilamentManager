import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("经典耗材颜色")
struct FilamentColorPresetTests {
    @Test("经典颜色名称、标识唯一且 Hex 合法")
    func classicColorsAreStable() {
        let presets = FilamentColorPreset.classic

        #expect(presets.count == 13)
        #expect(Set(presets.map(\.id)).count == presets.count)
        #expect(Set(presets.map(\.name)).count == presets.count)
        #expect(
            presets.allSatisfy {
                $0.hex.range(of: #"^#[0-9A-F]{6}$"#, options: .regularExpression) != nil
            }
        )
        #expect(FilamentColorPreset.defaultPreset.name == "黑色")
        #expect(FilamentColorPreset.defaultPreset.hex == "#111111")
    }
}
