import Foundation
import Observation

@MainActor
@Observable
final class PrinterConnectionController {
    private let keychain = KeychainStore()
    private var service: K2ReadOnlyService?

    var host: String {
        didSet { UserDefaults.standard.set(host, forKey: "k2-host") }
    }
    var port: Int {
        didSet { UserDefaults.standard.set(port, forKey: "k2-port") }
    }
    var apiKey = ""
    private(set) var isConnected = false
    private(set) var statusText = "未连接"
    private(set) var availableObjects: [String] = []
    private(set) var lastSeenAt: Date?
    init() {
        host = UserDefaults.standard.string(forKey: "k2-host") ?? ""
        let savedPort = UserDefaults.standard.integer(forKey: "k2-port")
        port = savedPort == 0 ? 4408 : savedPort
        apiKey = (try? keychain.readString(account: "k2-api-key")) ?? ""
    }

    var cfsStatusText: String { "未验证，使用手动槽位绑定" }

    func connect() async {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, port > 0 && port <= 65_535 else {
            statusText = "请输入有效的 K2 地址和端口"
            return
        }
        statusText = "正在连接"
        do {
            if apiKey.isEmpty {
                try? keychain.delete(account: "k2-api-key")
            } else {
                try keychain.saveString(apiKey, account: "k2-api-key")
            }
            let service = K2ReadOnlyService(
                connection: MoonrakerConnection(host: trimmed, port: port),
                apiKey: apiKey.isEmpty ? nil : apiKey
            )
            let capabilities = try await service.verifyConnection()
            self.service = service
            availableObjects = capabilities.availableObjects.sorted()
            isConnected = true
            lastSeenAt = .now
            statusText = "实验性只读连接成功（不导入任务）"
        } catch {
            isConnected = false
            statusText = error.localizedDescription
        }
    }

    func disconnect() {
        service = nil
        isConnected = false
        statusText = "未连接"
    }
}
