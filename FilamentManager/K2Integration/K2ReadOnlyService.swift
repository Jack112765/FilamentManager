import Foundation

actor K2ReadOnlyService: PrinterStatusProviding {
    private let http: MoonrakerHTTPClient
    private let websocket: MoonrakerWebSocketClient

    init(connection: MoonrakerConnection, apiKey: String? = nil) {
        http = MoonrakerHTTPClient(connection: connection, apiKey: apiKey)
        websocket = MoonrakerWebSocketClient(connection: connection, apiKey: apiKey)
    }

    func verifyConnection() async throws -> PrinterCapabilities {
        let info = try await http.printerInfo()
        let list = try await http.objectList()
        let capabilities = PrinterCapabilities(
            state: info.result.state,
            availableObjects: Set(list.result.objects)
        )
        guard capabilities.supportsStandardJobStatus else {
            throw MoonrakerClientError.requiredObjectUnavailable("print_stats")
        }
        return capabilities
    }

    func currentSnapshot() async throws -> PrinterSnapshot {
        try await http.currentStatus().result.status.snapshot()
    }

    nonisolated func statusUpdates() async -> AsyncThrowingStream<PrinterSnapshot, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task {
                let delays: [UInt64] = [1, 2, 4, 8, 15]
                var failureCount = 0
                while !Task.isCancelled {
                    do {
                        let stream = await self.websocket.updates()
                        for try await snapshot in stream {
                            failureCount = 0
                            continuation.yield(snapshot)
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        let delay = delays[min(failureCount, delays.count - 1)]
                        failureCount += 1
                        try? await Task.sleep(for: .seconds(delay))
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    func stop() async {
        await websocket.cancel()
    }
}

