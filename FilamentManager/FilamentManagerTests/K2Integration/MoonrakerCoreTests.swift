import Foundation
import Testing
#if canImport(FilamentManagerCore)
@testable import FilamentManagerCore
#else
@testable import FilamentManager
#endif

@Suite("Moonraker 只读核心")
struct MoonrakerCoreTests {
    @Test("解码标准 print_stats")
    func decodesPrintStats() throws {
        let data = Data(
            """
            {
              "result": {
                "eventtime": 123.5,
                "status": {
                  "print_stats": {
                    "filename": "demo.gcode",
                    "total_duration": 100.5,
                    "print_duration": 90.0,
                    "filament_used": 1234.5,
                    "state": "printing",
                    "message": "",
                    "unknown_future_field": 42
                  },
                  "virtual_sdcard": {
                    "progress": 0.42,
                    "is_active": true
                  }
                }
              }
            }
            """.utf8
        )

        let response = try JSONDecoder().decode(MoonrakerObjectQueryResponse.self, from: data)
        #expect(response.result.status.printStats?.filename == "demo.gcode")
        #expect(response.result.status.printStats?.state == .printing)
        #expect(response.result.status.printStats?.filamentUsedMM == 1234.5)
        #expect(response.result.status.virtualSDCard?.progress == 0.42)
    }

    @Test("未知任务状态安全降级")
    func unknownJobStateFallsBack() throws {
        let state = try JSONDecoder().decode(
            MoonrakerJobState.self,
            from: Data(#""new-firmware-state""#.utf8)
        )
        #expect(state == .unknown)
    }

    @Test("只允许状态接口")
    func endpointPolicyRejectsControl() {
        #expect(ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: "/printer/info"))
        #expect(ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: "/printer/objects/list"))
        #expect(ReadOnlyEndpointPolicy.isAllowed(method: "POST", path: "/printer/objects/query"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "POST", path: "/printer/print/start"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "POST", path: "/printer/gcode/script"))
        #expect(!ReadOnlyEndpointPolicy.isAllowed(method: "DELETE", path: "/server/files/gcodes/a.gcode"))
    }
}

