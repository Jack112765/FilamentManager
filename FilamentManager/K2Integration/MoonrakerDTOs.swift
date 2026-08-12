import Foundation

struct MoonrakerPrinterInfoResponse: Codable, Sendable {
    struct Result: Codable, Sendable {
        let state: String
        let stateMessage: String?

        enum CodingKeys: String, CodingKey {
            case state
            case stateMessage = "state_message"
        }
    }
    let result: Result
}

struct MoonrakerObjectListResponse: Codable, Sendable {
    struct Result: Codable, Sendable {
        let objects: [String]
    }
    let result: Result
}
