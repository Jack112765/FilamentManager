import Foundation

actor K2ReadOnlyService {
    private let http: MoonrakerHTTPClient

    init(connection: MoonrakerConnection, apiKey: String? = nil) {
        http = MoonrakerHTTPClient(connection: connection, apiKey: apiKey)
    }

    func verifyConnection() async throws -> PrinterCapabilities {
        let info = try await http.printerInfo()
        let list = try await http.objectList()
        return PrinterCapabilities(
            state: info.result.state,
            availableObjects: Set(list.result.objects)
        )
    }
}
