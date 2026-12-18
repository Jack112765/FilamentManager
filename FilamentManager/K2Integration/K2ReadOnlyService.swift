import Foundation

actor K2ReadOnlyService: K2PrinterServiceProtocol {
    private let http: MoonrakerHTTPClient

    init(
        connection: MoonrakerConnection,
        apiKey: String? = nil,
        session: URLSession = MoonrakerHTTPClient.sharedLocalSession
    ) {
        http = MoonrakerHTTPClient(connection: connection, apiKey: apiKey, session: session)
    }

    func verifyConnection() async throws -> PrinterCapabilities {
        let info = try await http.printerInfo()
        let list = try await http.objectList()
        return PrinterCapabilities(
            state: info.result.state,
            availableObjects: Set(list.result.objects),
            hostname: info.result.hostname
        )
    }

    func currentSlots() async throws -> CFSAvailability {
        let response = try await http.boxStatus()
        return K2CFSParser.parse(response)
    }

    func recentHistoryJobs(limit: Int = 20) async throws -> [MoonrakerHistoryJobDTO] {
        let response = try await http.recentHistory(limit: limit)
        return response.result.jobs
    }
}
