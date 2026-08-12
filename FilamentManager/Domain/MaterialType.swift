import Foundation

struct MaterialType: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    let rawValue: String

    var id: String { rawValue }

    init(rawValue: String) {
        self.rawValue = rawValue.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static let pla = MaterialType(rawValue: "PLA")
    static let petg = MaterialType(rawValue: "PETG")
    static let abs = MaterialType(rawValue: "ABS")
    static let asa = MaterialType(rawValue: "ASA")
    static let tpu = MaterialType(rawValue: "TPU")
    static let pa = MaterialType(rawValue: "PA")
    static let pc = MaterialType(rawValue: "PC")
    static let plaCF = MaterialType(rawValue: "PLA-CF")
    static let petgCF = MaterialType(rawValue: "PETG-CF")
    static let ppaCF = MaterialType(rawValue: "PPA-CF")

    static let common: [MaterialType] = [
        .pla, .petg, .abs, .asa, .tpu, .pa, .pc, .plaCF, .petgCF, .ppaCF
    ]

    var defaultDensityGPerCM3: Decimal {
        switch self {
        case .pla, .plaCF: 1.24
        case .petg, .petgCF: 1.27
        case .abs, .asa: 1.04
        case .tpu: 1.21
        case .pa: 1.14
        case .pc: 1.20
        case .ppaCF: 1.18
        default: 1.24
        }
    }
}

