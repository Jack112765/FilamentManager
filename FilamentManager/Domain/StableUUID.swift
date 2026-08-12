import CryptoKit
import Foundation

enum StableUUID {
    static func make(namespace: String, value: String) -> UUID {
        let digest = SHA256.hash(data: Data("\(namespace)\n\(value)".utf8))
        let hex = digest.prefix(16).map { String(format: "%02x", $0) }.joined()
        let value = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20).prefix(12))"
        return UUID(uuidString: value)!
    }
}
