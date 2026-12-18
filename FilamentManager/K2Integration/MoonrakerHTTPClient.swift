import Foundation

enum MoonrakerClientError: Error, LocalizedError, Equatable {
    case invalidAddress
    case disallowedRequest(String)
    case invalidResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "K2 地址无效"
        case .disallowedRequest(let path): "已阻止非只读请求：\(path)"
        case .invalidResponse: "K2 返回了无法识别的数据"
        case .httpStatus(let code): "K2 返回 HTTP \(code)"
        }
    }
}

struct MoonrakerConnection: Codable, Equatable, Sendable {
    var host: String
    var port: Int = 4408

    var httpBaseURL: URL? {
        URL(string: "http://\(host):\(port)")
    }

}

actor MoonrakerHTTPClient {
    private let connection: MoonrakerConnection
    private let session: URLSession
    private let apiKey: String?

    static let sharedLocalSession: URLSession = makeLocalSession()

    static func makeLocalSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 12
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }

    init(
        connection: MoonrakerConnection,
        apiKey: String? = nil,
        session: URLSession = MoonrakerHTTPClient.sharedLocalSession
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

    func boxStatus() async throws -> MoonrakerBoxQueryResponse {
        try await get(
            path: "/printer/objects/query",
            queryItems: [
                URLQueryItem(name: "box", value: nil),
                URLQueryItem(name: "filament_rack", value: nil)
            ]
        )
    }

    func recentHistory(limit: Int = 20) async throws -> MoonrakerHistoryListResponse {
        let clamped = min(max(limit, 1), 100)
        return try await get(
            path: "/server/history/list",
            queryItems: [URLQueryItem(name: "limit", value: String(clamped))]
        )
    }

    private func get<Response: Decodable>(
        path: String,
        queryItems: [URLQueryItem]? = nil
    ) async throws -> Response {
        guard let baseURL = connection.httpBaseURL,
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        else { throw MoonrakerClientError.invalidAddress }
        components.path = path
        components.queryItems = queryItems
        guard let url = components.url else { throw MoonrakerClientError.invalidAddress }
        let policyPath = url.path
        guard ReadOnlyEndpointPolicy.isAllowed(
            method: "GET",
            path: policyPath,
            queryItems: queryItems
        ) else {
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
