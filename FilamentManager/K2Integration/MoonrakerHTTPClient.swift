import Foundation

enum MoonrakerClientError: Error, LocalizedError, Equatable {
    case invalidAddress
    case disallowedRequest(String)
    case invalidResponse
    case httpStatus(Int)
    case requiredObjectUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "K2 地址无效"
        case .disallowedRequest(let path): "已阻止非只读请求：\(path)"
        case .invalidResponse: "K2 返回了无法识别的数据"
        case .httpStatus(let code): "K2 返回 HTTP \(code)"
        case .requiredObjectUnavailable(let object): "K2 未提供 \(object)"
        }
    }
}

struct MoonrakerConnection: Codable, Equatable, Sendable {
    var host: String
    var port: Int = 4408

    var httpBaseURL: URL? {
        URL(string: "http://\(host):\(port)")
    }

    var webSocketURL: URL? {
        URL(string: "ws://\(host):\(port)/websocket")
    }
}

actor MoonrakerHTTPClient {
    private let connection: MoonrakerConnection
    private let session: URLSession
    private let apiKey: String?

    init(
        connection: MoonrakerConnection,
        apiKey: String? = nil,
        session: URLSession = .shared
    ) {
        self.connection = connection
        self.apiKey = apiKey
        self.session = session
    }

    func printerInfo() async throws -> MoonrakerPrinterInfoResponse {
        try await get(path: "/printer/info")
    }

    func objectList() async throws -> MoonrakerObjectListResponse {
        try await get(path: "/printer/objects/list")
    }

    func currentStatus() async throws -> MoonrakerObjectQueryResponse {
        try await get(path: "/printer/objects/query?print_stats&virtual_sdcard")
    }

    private func get<Response: Decodable>(path: String) async throws -> Response {
        guard let baseURL = connection.httpBaseURL,
              let url = URL(string: path, relativeTo: baseURL)
        else { throw MoonrakerClientError.invalidAddress }
        let policyPath = url.path
        guard ReadOnlyEndpointPolicy.isAllowed(method: "GET", path: policyPath) else {
            throw MoonrakerClientError.disallowedRequest(policyPath)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 8
        if let apiKey, !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw MoonrakerClientError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw MoonrakerClientError.httpStatus(http.statusCode)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw MoonrakerClientError.invalidResponse
        }
    }
}

