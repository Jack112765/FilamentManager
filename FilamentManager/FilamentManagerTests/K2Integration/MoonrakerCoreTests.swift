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

    @Test("允许只读查询 box 与 filament_rack 并拒绝其他查询参数")
    func endpointPolicyAllowsReadOnlyBoxQuery() {
        #expect(
            ReadOnlyEndpointPolicy.isAllowed(
                method: "GET",
                path: "/printer/objects/query",
                queryItems: [
                    URLQueryItem(name: "box", value: nil),
                    URLQueryItem(name: "filament_rack", value: nil)
                ]
            )
        )
        #expect(
            !ReadOnlyEndpointPolicy.isAllowed(
                method: "GET",
                path: "/printer/objects/query",
                queryItems: []
            )
        )
        #expect(
            !ReadOnlyEndpointPolicy.isAllowed(
                method: "GET",
                path: "/printer/objects/query",
                queryItems: [URLQueryItem(name: "gcode_macro", value: nil)]
            )
        )
        #expect(
            !ReadOnlyEndpointPolicy.isAllowed(
                method: "POST",
                path: "/printer/objects/query",
                queryItems: [URLQueryItem(name: "box", value: nil)]
            )
        )
    }

    @Test("正确解析 K2 实机 box 遥测载荷并兼容未连接单元的异构字段")
    func parsesRealK2BoxTelemetryPayload() throws {
        let data = Data(
            """
            {
              "result": {
                "eventtime": 1793610.97,
                "status": {
                  "box": {
                    "state": "connect",
                    "same_material": [
                      ["000002", "026eeee", ["T1A"], "PLA"],
                      ["001001", "0ffffff", ["T1B"], "PLA"],
                      ["001601", "0000000", ["T1C"], "PLA"],
                      ["000001", "08a43ff", ["T1D"], "PLA"]
                    ],
                    "T1": {
                      "state": "connect",
                      "temperature": "26",
                      "dry_and_humidity": "42",
                      "measuring_wheel": -169750.6,
                      "version": "1.5.3",
                      "sn": "REDACTED",
                      "vender": ["unknown", "unknown", "unknown", "unknown"],
                      "color_value": ["026eeee", "0ffffff", "0000000", "08a43ff"],
                      "material_type": ["000002", "001001", "001601", "000001"],
                      "uuid": [33, 70, 48]
                    },
                    "T2": {
                      "state": "None",
                      "temperature": "None",
                      "dry_and_humidity": "None",
                      "measuring_wheel": "None",
                      "version": "-1",
                      "sn": "-1",
                      "vender": ["-1", "-1", "-1", "-1"],
                      "color_value": ["-1", "-1", "-1", "-1"],
                      "material_type": ["-1", "-1", "-1", "-1"],
                      "uuid": "None"
                    }
                  }
                }
              }
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(MoonrakerBoxQueryResponse.self, from: data)
        let availability = K2CFSParser.parse(decoded)

        guard case .verified(let telemetry) = availability else {
            Issue.record("预期解析为 verified 状态")
            return
        }

        #expect(telemetry.isConnected)
        #expect(telemetry.temperatureCelsius == 26)
        #expect(telemetry.humidityPercent == 42)
        #expect(telemetry.firmwareVersion == "1.5.3")
        #expect(telemetry.slots.count == 4)
        #expect(telemetry.slots.allSatisfy { $0.isPresent && $0.material == "PLA" })
        #expect(telemetry.slots.map(\.colorHex) == ["#26EEEE", "#FFFFFF", "#000000", "#8A43FF"])
        #expect(
            telemetry.slots.compactMap(\.colorHex).map(K2CFSParser.inferColorName(for:))
                == ["青色", "白色", "黑色", "紫色"]
        )
    }

    @Test("允许只读查询 /server/history/list 并正确解码 K2 历史任务")
    func endpointPolicyAndDecodingSupportK2HistoryList() throws {
        #expect(
            ReadOnlyEndpointPolicy.isAllowed(
                method: "GET",
                path: "/server/history/list",
                queryItems: [URLQueryItem(name: "limit", value: "20")]
            )
        )
        #expect(
            !ReadOnlyEndpointPolicy.isAllowed(
                method: "GET",
                path: "/server/history/list",
                queryItems: [URLQueryItem(name: "limit", value: "999")]
            )
        )
        #expect(
            !ReadOnlyEndpointPolicy.isAllowed(
                method: "POST",
                path: "/server/history/list",
                queryItems: [URLQueryItem(name: "limit", value: "20")]
            )
        )

        let data = Data(
            """
            {
              "result": {
                "count": 126,
                "jobs": [
                  {
                    "job_id": "00007D",
                    "filename": "结构07.stl_PLA_40m48s.gcode",
                    "status": "completed",
                    "start_time": 1795620592.69,
                    "end_time": 1795623225.04,
                    "print_duration": 2589.92,
                    "filament_used": 3250.34
                  },
                  {
                    "job_id": "00007E",
                    "filename": "/mnt/UDISK/printer_data/gcodes/live.gcode",
                    "status": "in_progress",
                    "start_time": 1795624000.0,
                    "filament_used": 100.0
                  }
                ]
              }
            }
            """.utf8
        )

        let decoded = try JSONDecoder().decode(MoonrakerHistoryListResponse.self, from: data)
        #expect(decoded.result.count == 126)
        #expect(decoded.result.jobs.count == 2)
        #expect(K2HistoryJobMapper.mapCompletedOrTerminalStatus(decoded.result.jobs[0].status) == .complete)
        #expect(K2HistoryJobMapper.mapCompletedOrTerminalStatus(decoded.result.jobs[1].status) == nil)
        #expect(
            K2HistoryJobMapper.cleanDisplayFilename(decoded.result.jobs[1].filename) == "live.gcode"
        )
    }

    @Test("统一取消判断同时识别 CancellationError 与 URLError.cancelled")
    func asyncCancellationRecognizesSwiftAndURLErrors() {
        let urlCancelled: Error = URLError(.cancelled)
        #expect(!(urlCancelled is CancellationError))
        #expect(AsyncCancellation.isCancellation(CancellationError()))
        #expect(AsyncCancellation.isCancellation(urlCancelled))
        #expect(!AsyncCancellation.isCancellation(URLError(.timedOut)))
        #expect(!AsyncCancellation.isCancellation(URLError(.cannotConnectToHost)))
    }
}

#if !canImport(FilamentManagerCore)
@Suite("打印机连接取消保护与并发状态")
@MainActor
struct PrinterConnectionControllerTests {
    nonisolated private static let sampleTelemetry = CFSBoxTelemetry(
        isConnected: true,
        temperatureCelsius: 25,
        humidityPercent: 40,
        firmwareVersion: "1.5.3",
        slots: [
            ExternalCFSSlot(slotIndex: 0, isPresent: true, material: "PLA", colorHex: "#FFFFFF"),
            ExternalCFSSlot(slotIndex: 1, isPresent: false),
            ExternalCFSSlot(slotIndex: 2, isPresent: false),
            ExternalCFSSlot(slotIndex: 3, isPresent: false)
        ]
    )

    private actor MockPrinterService: K2PrinterServiceProtocol {
        var verifyError: Error?
        var slotsError: Error?
        var historyError: Error?
        var slotsDelayGate: AsyncStream<Void>?
        var slotsStartedHandler: (@Sendable () -> Void)?

        func setErrors(verify: Error? = nil, slots: Error? = nil, history: Error? = nil) {
            verifyError = verify
            slotsError = slots
            historyError = history
        }

        func setSlotsGate(
            stream: AsyncStream<Void>?,
            onStart: (@Sendable () -> Void)? = nil
        ) {
            slotsDelayGate = stream
            slotsStartedHandler = onStart
        }

        func verifyConnection() async throws -> PrinterCapabilities {
            if let verifyError { throw verifyError }
            return PrinterCapabilities(
                state: "ready",
                availableObjects: ["box", "filament_rack"],
                hostname: "K2-Mock"
            )
        }

        func currentSlots() async throws -> CFSAvailability {
            if let stream = slotsDelayGate {
                slotsDelayGate = nil
                let notify = slotsStartedHandler
                slotsStartedHandler = nil
                notify?()
                for await _ in stream { break }
            }
            if let slotsError { throw slotsError }
            return .verified(PrinterConnectionControllerTests.sampleTelemetry)
        }

        func recentHistoryJobs(limit: Int) async throws -> [MoonrakerHistoryJobDTO] {
            if let historyError { throw historyError }
            return []
        }
    }

    private final class AtomicCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0

        func increment() {
            lock.lock()
            value += 1
            lock.unlock()
        }

        var count: Int {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "filament-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    @Test("已连接状态下遇到 CancellationError 或 URLError.cancelled 不中断连接且不回退扫描")
    func preservesConnectedStateOnCancellationAndURLErrorCancelled() async throws {
        let mock = MockPrinterService()
        let discoverCounter = AtomicCounter()
        let controller = PrinterConnectionController(
            userDefaults: makeIsolatedDefaults(),
            usesKeychain: false,
            serviceFactory: { _, _ in mock },
            discoverPrinter: { _ in
                discoverCounter.increment()
                return nil
            }
        )
        controller.host = "192.168.1.99"
        await controller.connect()

        #expect(controller.isConnected)
        #expect(controller.statusText == "已连接 K2-Mock")
        #expect(controller.cfsAvailability == .verified(Self.sampleTelemetry))

        let cancellationErrors: [Error] = [CancellationError(), URLError(.cancelled)]
        for error in cancellationErrors {
            await mock.setErrors(slots: error, history: error)

            await #expect(throws: CancellationError.self) {
                _ = try await controller.ensureConnectedAndFetchCFS()
            }
            #expect(controller.isConnected)
            #expect(controller.statusText == "已连接 K2-Mock")
            #expect(controller.cfsAvailability == .verified(Self.sampleTelemetry))
            #expect(!controller.isBusy)

            await #expect(throws: CancellationError.self) {
                _ = try await controller.ensureConnectedAndFetchHistory(limit: 10)
            }
            #expect(controller.isConnected)
            #expect(controller.statusText == "已连接 K2-Mock")
            #expect(controller.cfsAvailability == .verified(Self.sampleTelemetry))
            #expect(!controller.isBusy)

            await controller.refreshCFS()
            #expect(controller.isConnected)
            #expect(controller.statusText == "已连接 K2-Mock")
            #expect(controller.cfsAvailability == .verified(Self.sampleTelemetry))
            #expect(!controller.isBusy)

            await mock.setErrors(verify: error)
            await controller.connect()
            #expect(controller.isConnected)
            #expect(controller.statusText == "已连接 K2-Mock")
            #expect(controller.cfsAvailability == .verified(Self.sampleTelemetry))
            #expect(!controller.isBusy)
        }

        #expect(discoverCounter.count == 0)
    }

    @Test("未连接状态下直连被取消时不回退局域网扫描并还原状态文案")
    func restoresStatusWithoutFallbackScanWhenDirectConnectCancelled() async {
        let mock = MockPrinterService()
        await mock.setErrors(verify: URLError(.cancelled))
        let discoverCounter = AtomicCounter()
        let controller = PrinterConnectionController(
            userDefaults: makeIsolatedDefaults(),
            usesKeychain: false,
            serviceFactory: { _, _ in mock },
            discoverPrinter: { _ in
                discoverCounter.increment()
                return nil
            }
        )
        controller.host = "192.168.1.99"

        await controller.connect()
        #expect(!controller.isConnected)
        #expect(controller.statusText == "未连接")
        #expect(!controller.isBusy)

        await #expect(throws: CancellationError.self) {
            _ = try await controller.ensureConnectedAndFetchCFS()
        }
        #expect(!controller.isConnected)
        #expect(controller.statusText == "未连接")
        #expect(!controller.isBusy)
        #expect(discoverCounter.count == 0)
    }

    @Test("并发请求下先结束的任务不会提前将 isBusy 复位为 false")
    func maintainsBusyCountAcrossConcurrentOperations() async {
        let mock = MockPrinterService()
        let controller = PrinterConnectionController(
            userDefaults: makeIsolatedDefaults(),
            usesKeychain: false,
            serviceFactory: { _, _ in mock },
            discoverPrinter: { _ in nil }
        )
        controller.host = "192.168.1.99"
        await controller.connect()

        let (slowGate, releaseSlow) = AsyncStream<Void>.makeStream()
        let (startedSignal, markStarted) = AsyncStream<Void>.makeStream()

        await mock.setSlotsGate(stream: slowGate) {
            markStarted.yield()
            markStarted.finish()
        }

        let slowTask = Task { @MainActor in
            await controller.refreshCFS()
        }

        for await _ in startedSignal { break }
        #expect(controller.isBusy)

        // 并发启动快速请求并等待其先完成，慢请求未结束前 isBusy 仍须保持为 true
        await controller.refreshCFS()
        #expect(controller.isBusy)

        releaseSlow.yield()
        releaseSlow.finish()
        await slowTask.value
        #expect(!controller.isBusy)
    }

    @Test("CFSViewModel 与 JobsViewModel 遭遇取消错误时静默返回不弹错误提示")
    func viewModelsSilenceCancellationErrors() async throws {
        let container = try ModelContainerFactory.makeInMemory()
        let mock = MockPrinterService()
        let controller = PrinterConnectionController(
            userDefaults: makeIsolatedDefaults(),
            usesKeychain: false,
            serviceFactory: { _, _ in mock },
            discoverPrinter: { _ in nil }
        )
        controller.host = "192.168.1.99"
        await controller.connect()
        await mock.setErrors(slots: URLError(.cancelled), history: URLError(.cancelled))

        let cfsVM = CFSViewModel(
            service: CFSSlotService(context: container.mainContext),
            inventory: InventoryRepository(context: container.mainContext),
            printerController: controller
        )
        let cfsResult = await cfsVM.performOneClickSync()
        #expect(!cfsResult)
        #expect(cfsVM.errorMessage == nil)

        let jobsVM = JobsViewModel(
            jobs: JobRepository(context: container.mainContext),
            inventory: InventoryRepository(context: container.mainContext),
            printerController: controller
        )
        let jobsResult = await jobsVM.syncFromK2()
        #expect(!jobsResult)
        #expect(jobsVM.errorMessage == nil)
    }
}
#endif
