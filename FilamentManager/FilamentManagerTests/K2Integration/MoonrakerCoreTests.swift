import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("实验性打印机诊断边界")
struct MoonrakerCoreTests {
    @Test("只解码诊断所需的打印机与对象信息")
    func decodesDiagnosticInfo() throws {
        let data = Data(
            """
            {
              "result": {
                "state": "ready",
                "state_message": "Printer is ready",
                "unknown_future_field": 42
              }
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(MoonrakerPrinterInfoResponse.self, from: data)
        #expect(response.result.state == "ready")
    }

    @Test("只允许状态接口")
    func endpointPolicyRejectsControl() {
        #expect(ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: "/printer/info"))
        #expect(ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: "/printer/objects/list"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: "/printer/objects/query"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "POST", path: "/printer/print/start"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "POST", path: "/printer/gcode/script"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "DELETE", path: "/server/files/gcodes/a.gcode"))
    }
}
