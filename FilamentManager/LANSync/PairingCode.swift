import Foundation

struct PairingCode: Equatable, Sendable {
    let code: String
    let expiresAt: Date
    private(set) var consumed = false

    init(now: Date = .now, digits: [Int] = (0..<6).map { _ in Int.random(in: 0...9) }) {
        precondition(digits.count == 6 && digits.allSatisfy { (0...9).contains($0) })
        code = digits.map(String.init).joined()
        expiresAt = now.addingTimeInterval(5 * 60)
    }

    func isValid(_ candidate: String, now: Date = .now) -> Bool {
        !consumed && now <= expiresAt && candidate == code
    }

    mutating func consume(_ candidate: String, now: Date = .now) -> Bool {
        guard isValid(candidate, now: now) else { return false }
        consumed = true
        return true
    }
}

