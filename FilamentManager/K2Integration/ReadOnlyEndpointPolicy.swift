import Foundation

enum ReadOnlyEndpointPolicy {
    private static let allowed: Set<String> = [
        "GET /printer/info",
        "GET /printer/objects/list"
    ]

    private static let allowedQueryObjects: Set<String> = [
        "box",
        "filament_rack"
    ]

    static func isAllowed(method: String, path: String) -> Bool {
        allowed.contains("\(method.uppercased()) \(path)")
    }

    static func isAllowed(
        method: String,
        path: String,
        queryItems: [URLQueryItem]?
    ) -> Bool {
        let normalizedMethod = method.uppercased()
        guard normalizedMethod == "GET" else { return false }
        if allowed.contains("\(normalizedMethod) \(path)") {
            return queryItems == nil || queryItems?.isEmpty == true
        }
        if path == "/printer/objects/query",
           let queryItems,
           !queryItems.isEmpty {
            return queryItems.allSatisfy { item in
                allowedQueryObjects.contains(item.name)
                    && (item.value == nil || item.value?.isEmpty == true)
            }
        }
        if path == "/server/history/list" {
            guard let queryItems, !queryItems.isEmpty else { return true }
            return queryItems.allSatisfy { item in
                item.name == "limit"
                    && item.value.flatMap(Int.init).map { (1...100).contains($0) } == true
            }
        }
        return false
    }
}
