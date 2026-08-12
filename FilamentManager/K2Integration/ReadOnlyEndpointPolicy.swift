import Foundation

enum ReadOnlyEndpointPolicy {
    private static let allowed: Set<String> = [
        "GET /printer/info",
        "GET /printer/objects/list"
    ]

    static func isAllowed(method: String, path: String) -> Bool {
        allowed.contains("\(method.uppercased()) \(path)")
    }
}
