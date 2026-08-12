import SwiftData
import Testing
@testable import FilamentManager

@MainActor
@Suite("应用启动")
struct AppSmokeTests {
    @Test("可以创建内存依赖图")
    func createsInMemoryDependencies() throws {
        let dependencies = try AppDependencies.makeInMemory()
        #expect(dependencies.modelContainer.configurations.count == 1)
    }
}

