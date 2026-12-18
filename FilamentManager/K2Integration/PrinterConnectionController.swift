import Foundation
import Observation

enum K2CFSSyncError: Error, LocalizedError, Equatable {
    case invalidPort
    case printerNotFound
    case cfsUnsupported
    case cfsDisconnected

    var errorDescription: String? {
        switch self {
        case .invalidPort:
            "打印机端口无效，请使用 1–65535 之间的端口。"
        case .printerNotFound:
            "未在当前局域网发现 K2 打印机，请确认打印机已开机并处于同一 Wi-Fi。"
        case .cfsUnsupported:
            "已连接打印机，但固件未开放 CFS 状态对象。"
        case .cfsDisconnected:
            "已连接打印机，但未检测到处于连接状态的 CFS 耗材盒。"
        }
    }
}

@MainActor
@Observable
final class PrinterConnectionController {
    typealias ServiceFactory = @Sendable (MoonrakerConnection, String?) -> any K2PrinterServiceProtocol
    typealias PrinterDiscoverer = @Sendable (Int) async throws -> (host: String, hostname: String?)?

    private let keychain = KeychainStore()
    private let userDefaults: UserDefaults
    private let usesKeychain: Bool
    private let serviceFactory: ServiceFactory
    private let discoverPrinter: PrinterDiscoverer
    private var service: (any K2PrinterServiceProtocol)?
    private var activeOperationCount = 0

    var host: String {
        didSet { userDefaults.set(host, forKey: "k2-host") }
    }
    var port: Int {
        didSet { userDefaults.set(port, forKey: "k2-port") }
    }
    var apiKey = ""
    private(set) var isConnected = false
    var isBusy: Bool { activeOperationCount > 0 }
    private(set) var statusText = "未连接"
    private(set) var printerHostname: String?
    private(set) var availableObjects: [String] = []
    private(set) var cfsAvailability: CFSAvailability = .unsupported
    private(set) var lastSeenAt: Date?

    init(
        userDefaults: UserDefaults = .standard,
        usesKeychain: Bool = true,
        serviceFactory: @escaping ServiceFactory = { connection, apiKey in
            K2ReadOnlyService(connection: connection, apiKey: apiKey)
        },
        discoverPrinter: @escaping PrinterDiscoverer = { port in
            try await K2LANDiscovery.discoverFirstPrinter(port: port)
        }
    ) {
        self.userDefaults = userDefaults
        self.usesKeychain = usesKeychain
        self.serviceFactory = serviceFactory
        self.discoverPrinter = discoverPrinter
        host = userDefaults.string(forKey: "k2-host") ?? ""
        let savedPort = userDefaults.integer(forKey: "k2-port")
        port = savedPort == 0 ? 4408 : savedPort
        apiKey = usesKeychain ? ((try? keychain.readString(account: "k2-api-key")) ?? "") : ""
    }

    private func beginOperation() {
        activeOperationCount += 1
    }

    private func endOperation() {
        activeOperationCount = max(0, activeOperationCount - 1)
    }

    var cfsStatusText: String {
        switch cfsAvailability {
        case .unsupported:
            return isConnected ? "未检测到 CFS 模块" : "未连接打印机"
        case .disconnected:
            return "CFS 未连接"
        case .verified(let telemetry):
            let presentCount = telemetry.slots.filter(\.isPresent).count
            var parts = ["已同步 CFS（\(presentCount)/4 槽在位"]
            if let temp = telemetry.temperatureCelsius {
                parts.append("\(temp)°C")
            }
            if let humidity = telemetry.humidityPercent {
                parts.append("湿度 \(humidity)%")
            }
            return parts.joined(separator: " · ") + "）"
        }
    }

    func connect() async {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, port > 0 && port <= 65_535 else {
            statusText = "请输入有效的 K2 地址和端口"
            return
        }
        guard !Task.isCancelled else { return }
        beginOperation()
        defer { endOperation() }
        let previousStatus = statusText
        statusText = "正在连接"
        do {
            _ = try await connectToHost(trimmed)
        } catch {
            if AsyncCancellation.isCancellation(error) {
                if statusText == "正在连接" {
                    statusText = previousStatus
                }
                return
            }
            isConnected = false
            cfsAvailability = .unsupported
            statusText = error.localizedDescription
        }
    }

    func refreshCFS() async {
        guard !Task.isCancelled else { return }
        guard isConnected, let service else {
            if !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await connect()
            }
            return
        }
        beginOperation()
        defer { endOperation() }
        do {
            let availability = try await service.currentSlots()
            try Task.checkCancellation()
            cfsAvailability = availability
            lastSeenAt = .now
            statusText = "已连接 \(printerHostname ?? host)"
        } catch {
            if AsyncCancellation.isCancellation(error) {
                // 页面切换等导致的任务取消不覆盖连接状态与状态栏
                return
            }
            statusText = error.localizedDescription
        }
    }

    func discoverAndConnect() async {
        guard port > 0 && port <= 65_535 else {
            statusText = K2CFSSyncError.invalidPort.localizedDescription
            return
        }
        guard !Task.isCancelled else { return }
        beginOperation()
        defer { endOperation() }
        let previousStatus = statusText
        let searchingStatus = "正在局域网搜索 K2 打印机…"
        statusText = searchingStatus
        do {
            guard let found = try await discoverPrinter(port) else {
                if Task.isCancelled {
                    if statusText == searchingStatus {
                        statusText = previousStatus
                    }
                    return
                }
                statusText = "未在当前局域网发现 K2 打印机，请确认设备已开机并位于同一 Wi-Fi，或手动输入 IP。"
                return
            }
            try Task.checkCancellation()
            host = found.host
            _ = try await connectToHost(found.host)
        } catch {
            if AsyncCancellation.isCancellation(error) {
                if statusText == searchingStatus {
                    statusText = previousStatus
                }
                return
            }
            isConnected = false
            cfsAvailability = .unsupported
            statusText = error.localizedDescription
        }
    }

    /// 一键同步入口：优先直连已配置主机，失败或未配置时自动局域网搜机并拉取最新 CFS 遥测。
    func ensureConnectedAndFetchCFS() async throws -> CFSBoxTelemetry {
        _ = try await performWithConnection { service in
            let availability = try await service.currentSlots()
            try Task.checkCancellation()
            self.cfsAvailability = availability
            self.lastSeenAt = .now
            self.statusText = "已连接 \(self.printerHostname ?? self.host)"
            return availability
        }

        switch cfsAvailability {
        case .verified(let telemetry):
            return telemetry
        case .disconnected:
            throw K2CFSSyncError.cfsDisconnected
        case .unsupported:
            throw K2CFSSyncError.cfsUnsupported
        }
    }

    func ensureConnectedAndFetchHistory(limit: Int = 20) async throws -> (hostname: String?, jobs: [MoonrakerHistoryJobDTO]) {
        let jobs = try await performWithConnection { service in
            let fetchedJobs = try await service.recentHistoryJobs(limit: limit)
            try Task.checkCancellation()
            self.lastSeenAt = .now
            self.statusText = "已连接 \(self.printerHostname ?? self.host)"
            return fetchedJobs
        }
        return (printerHostname ?? host, jobs)
    }

    private func performWithConnection<Result>(
        operation: (any K2PrinterServiceProtocol) async throws -> Result
    ) async throws -> Result {
        try Task.checkCancellation()
        guard port > 0 && port <= 65_535 else {
            throw K2CFSSyncError.invalidPort
        }
        beginOperation()
        defer { endOperation() }
        let previousStatus = statusText

        if isConnected, let service {
            do {
                let result = try await operation(service)
                try Task.checkCancellation()
                return result
            } catch {
                if AsyncCancellation.isCancellation(error) {
                    throw CancellationError()
                }
                isConnected = false
                self.service = nil
            }
        }

        try Task.checkCancellation()
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            statusText = "正在连接"
            do {
                _ = try await connectToHost(trimmed)
                try Task.checkCancellation()
                if let service {
                    let result = try await operation(service)
                    try Task.checkCancellation()
                    return result
                }
            } catch {
                if AsyncCancellation.isCancellation(error) {
                    if statusText == "正在连接" {
                        statusText = previousStatus
                    }
                    throw CancellationError()
                }
                isConnected = false
                self.service = nil
            }
        }

        try Task.checkCancellation()
        let searchingStatus = "正在局域网搜索 K2 打印机…"
        statusText = searchingStatus
        let found: (host: String, hostname: String?)?
        do {
            found = try await discoverPrinter(port)
        } catch {
            if AsyncCancellation.isCancellation(error) {
                if statusText == searchingStatus {
                    statusText = previousStatus
                }
                throw CancellationError()
            }
            isConnected = false
            cfsAvailability = .unsupported
            statusText = error.localizedDescription
            throw error
        }
        if Task.isCancelled {
            if statusText == searchingStatus {
                statusText = previousStatus
            }
            throw CancellationError()
        }
        guard let found else {
            isConnected = false
            cfsAvailability = .unsupported
            statusText = K2CFSSyncError.printerNotFound.localizedDescription
            throw K2CFSSyncError.printerNotFound
        }
        host = found.host
        do {
            _ = try await connectToHost(found.host)
            try Task.checkCancellation()
            guard let service else {
                throw K2CFSSyncError.printerNotFound
            }
            let result = try await operation(service)
            try Task.checkCancellation()
            return result
        } catch {
            if AsyncCancellation.isCancellation(error) {
                if statusText == searchingStatus {
                    statusText = previousStatus
                }
                throw CancellationError()
            }
            isConnected = false
            cfsAvailability = .unsupported
            statusText = error.localizedDescription
            throw error
        }
    }

    func disconnect() {
        service = nil
        isConnected = false
        printerHostname = nil
        cfsAvailability = .unsupported
        statusText = "未连接"
    }

    @discardableResult
    private func connectToHost(_ trimmedHost: String) async throws -> CFSAvailability {
        try Task.checkCancellation()
        if usesKeychain {
            if apiKey.isEmpty {
                try? keychain.delete(account: "k2-api-key")
            } else {
                try keychain.saveString(apiKey, account: "k2-api-key")
            }
        }
        let service = serviceFactory(
            MoonrakerConnection(host: trimmedHost, port: port),
            apiKey.isEmpty ? nil : apiKey
        )
        let capabilities = try await service.verifyConnection()
        try Task.checkCancellation()
        let availability: CFSAvailability
        if capabilities.availableObjects.contains("box") {
            availability = try await service.currentSlots()
        } else {
            availability = .unsupported
        }
        try Task.checkCancellation()
        self.service = service
        printerHostname = capabilities.hostname
        availableObjects = capabilities.availableObjects.sorted()
        cfsAvailability = availability
        isConnected = true
        lastSeenAt = .now
        statusText = "已连接 \(capabilities.hostname ?? trimmedHost)"
        return availability
    }
}
