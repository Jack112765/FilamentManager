import Foundation

private struct MoonrakerStatusNotification: Decodable {
    let method: String
    let params: MoonrakerStatusNotificationParams
}

private struct MoonrakerStatusNotificationParams: Decodable {
    let status: MoonrakerStatusPayload

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        status = try container.decode(MoonrakerStatusPayload.self)
    }
}

actor MoonrakerWebSocketClient {
    private let connection: MoonrakerConnection
    private let apiKey: String?
    private let session: URLSession
    private var task: URLSessionWebSocketTask?

    init(
        connection: MoonrakerConnection,
        apiKey: String? = nil,
        session: URLSession = .shared
    ) {
        self.connection = connection
        self.apiKey = apiKey
        self.session = session
    }

    func updates() -> AsyncThrowingStream<PrinterSnapshot, Error> {
        AsyncThrowingStream { continuation in
            let worker = Task {
                do {
                    try await self.connectAndReceive(continuation: continuation)
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in worker.cancel() }
        }
    }

    func cancel() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func connectAndReceive(
        continuation: AsyncThrowingStream<PrinterSnapshot, Error>.Continuation
    ) async throws {
        guard let url = connection.webSocketURL else {
            throw MoonrakerClientError.invalidAddress
        }
        let socket = session.webSocketTask(with: url)
        task = socket
        socket.resume()

        if let apiKey, !apiKey.isEmpty {
            try await sendRPC(
                socket: socket,
                method: "server.connection.identify",
                paramsJSON: #"{"client_name":"FilamentManager","version":"1.0","type":"other","url":"","api_key":"\#(apiKey)"}"#,
                id: 1
            )
        }
        try await sendRPC(
            socket: socket,
            method: "printer.objects.subscribe",
            paramsJSON: #"{"objects":{"print_stats":null,"virtual_sdcard":null}}"#,
            id: 2
        )

        while !Task.isCancelled {
            let message = try await socket.receive()
            let data: Data
            switch message {
            case .data(let value): data = value
            case .string(let value): data = Data(value.utf8)
            @unknown default: continue
            }
            if let response = try? JSONDecoder().decode(
                MoonrakerRPCResponse<MoonrakerSubscriptionResult>.self,
                from: data
            ) {
                continuation.yield(response.result.status.snapshot())
                continue
            }
            if let notification = try? JSONDecoder().decode(
                MoonrakerStatusNotification.self,
                from: data
            ), notification.method == "notify_status_update" {
                continuation.yield(notification.params.status.snapshot())
            }
        }
    }

    private func sendRPC(
        socket: URLSessionWebSocketTask,
        method: String,
        paramsJSON: String,
        id: Int
    ) async throws {
        guard ReadOnlyEndpointPolicy.allowedRPCMethods.contains(method) else {
            throw MoonrakerClientError.disallowedRequest(method)
        }
        let json = #"{"jsonrpc":"2.0","method":"\#(method)","params":\#(paramsJSON),"id":\#(id)}"#
        try await socket.send(.string(json))
    }
}

