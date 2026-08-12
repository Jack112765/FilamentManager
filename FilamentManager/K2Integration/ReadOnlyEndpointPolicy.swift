import Foundation

enum ReadOnlyEndpointPolicy {
    private static let allowed: Set<String> = [
        "GET /printer/info",
        "GET /printer/objects/list",
        "GET /printer/objects/query",
        "POST /printer/objects/query"
    ]

    static func isAllowed(method: String, path: String) -> Bool {
        allowed.contains("\(method.uppercased()) \(path)")
    }

    static let allowedRPCMethods: Set<String> = [
        "server.connection.identify",
        "printer.info",
        "printer.objects.list",
        "printer.objects.query",
        "printer.objects.subscribe"
    ]
}

