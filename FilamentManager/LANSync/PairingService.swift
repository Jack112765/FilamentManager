import Foundation
import Observation

@MainActor
@Observable
final class PairingService {
    private let keychain: KeychainStore
    private(set) var currentCode = PairingCode()

    init(keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
    }

    func refreshCode() {
        currentCode = PairingCode()
    }

    func evaluate(_ request: PairRequestDTO, now: Date = .now) -> PairResponseDTO {
        let account = trustAccount(deviceID: request.deviceID)
        if let supplied = request.trustedToken,
           let stored = try? keychain.readString(account: account),
           supplied == stored {
            return PairResponseDTO(accepted: true, trustedToken: stored, message: "已信任")
        }
        guard let code = request.code, currentCode.consume(code, now: now) else {
            return PairResponseDTO(accepted: false, trustedToken: nil, message: "配对码无效或已过期")
        }
        let token = Self.makeToken()
        do {
            try keychain.saveString(token, account: account)
            refreshCode()
            return PairResponseDTO(accepted: true, trustedToken: token, message: "配对成功")
        } catch {
            return PairResponseDTO(accepted: false, trustedToken: nil, message: "无法保存配对凭据")
        }
    }

    func savedHubToken(hubName: String) -> String? {
        try? keychain.readString(account: "paired-hub-\(hubName)")
    }

    func saveHubToken(_ token: String, hubName: String) throws {
        try keychain.saveString(token, account: "paired-hub-\(hubName)")
    }

    func forgetHub(hubName: String) throws {
        try keychain.delete(account: "paired-hub-\(hubName)")
    }

    func revoke(deviceID: UUID) throws {
        try keychain.delete(account: trustAccount(deviceID: deviceID))
    }

    private func trustAccount(deviceID: UUID) -> String {
        "trusted-device-\(deviceID.uuidString)"
    }

    private static func makeToken() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "")
            + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    }
}

