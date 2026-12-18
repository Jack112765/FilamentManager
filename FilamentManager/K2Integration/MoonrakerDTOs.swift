import Foundation

struct MoonrakerPrinterInfoResponse: Codable, Sendable {
    struct Result: Codable, Sendable {
        let state: String
        let stateMessage: String?
        let hostname: String?

        enum CodingKeys: String, CodingKey {
            case state
            case stateMessage = "state_message"
            case hostname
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

struct MoonrakerBoxQueryResponse: Decodable, Sendable {
    struct Result: Decodable, Sendable {
        struct Status: Decodable, Sendable {
            let box: MoonrakerBoxObjectDTO?
        }
        let status: Status
    }
    let result: Result
}

struct MoonrakerSameMaterialEntry: Equatable, Sendable {
    let materialCode: String
    let colorRaw: String
    let slotCodes: [String]
    let materialName: String

    init(
        materialCode: String,
        colorRaw: String,
        slotCodes: [String],
        materialName: String
    ) {
        self.materialCode = materialCode
        self.colorRaw = colorRaw
        self.slotCodes = slotCodes
        self.materialName = materialName
    }

    fileprivate init(fromUnkeyed container: inout UnkeyedDecodingContainer) throws {
        materialCode = try container.decode(String.self)
        colorRaw = try container.decode(String.self)
        slotCodes = try container.decode([String].self)
        materialName = try container.decode(String.self)
    }
}

struct MoonrakerCFSUnitDTO: Decodable, Sendable {
    let state: String?
    let temperature: String?
    let dryAndHumidity: String?
    let version: String?
    let vender: [String]?
    let colorValue: [String]?
    let materialType: [String]?

    enum CodingKeys: String, CodingKey {
        case state
        case temperature
        case dryAndHumidity = "dry_and_humidity"
        case version
        case vender
        case colorValue = "color_value"
        case materialType = "material_type"
    }
}

struct MoonrakerBoxObjectDTO: Decodable, Sendable {
    let state: String?
    let sameMaterial: [MoonrakerSameMaterialEntry]
    let unitT1: MoonrakerCFSUnitDTO?

    enum CodingKeys: String, CodingKey {
        case state
        case sameMaterial = "same_material"
        case unitT1 = "T1"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        unitT1 = try container.decodeIfPresent(MoonrakerCFSUnitDTO.self, forKey: .unitT1)

        var entries: [MoonrakerSameMaterialEntry] = []
        if var listContainer = try? container.nestedUnkeyedContainer(forKey: .sameMaterial) {
            while !listContainer.isAtEnd {
                if var entryContainer = try? listContainer.nestedUnkeyedContainer() {
                    if let entry = try? MoonrakerSameMaterialEntry(fromUnkeyed: &entryContainer) {
                        entries.append(entry)
                    }
                } else {
                    _ = try? listContainer.decode(SkippedJSONElement.self)
                }
            }
        }
        sameMaterial = entries
    }
}

private struct SkippedJSONElement: Decodable {
    init(from decoder: Decoder) throws {}
}

enum K2CFSParser {
    private static let slotCodes = ["T1A", "T1B", "T1C", "T1D"]

    static func normalizeColorHex(_ raw: String?) -> String? {
        guard var cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !cleaned.isEmpty
        else { return nil }
        let lowered = cleaned.lowercased()
        guard lowered != "-1", lowered != "none" else { return nil }

        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        } else if lowered.hasPrefix("0x") {
            cleaned.removeFirst(2)
        }
        guard cleaned.allSatisfy({ $0.isHexDigit }) else { return nil }
        switch cleaned.count {
        case 6:
            return "#\(cleaned.uppercased())"
        case 7, 8:
            return "#\(cleaned.suffix(6).uppercased())"
        default:
            return nil
        }
    }

    static func parse(_ response: MoonrakerBoxQueryResponse) -> CFSAvailability {
        guard let box = response.result.status.box else { return .unsupported }
        guard box.state?.lowercased() == "connect",
              let unit = box.unitT1,
              unit.state?.lowercased() == "connect"
        else { return .disconnected }

        let temperature = unit.temperature.flatMap {
            Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let humidity = unit.dryAndHumidity.flatMap {
            Int($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let firmware = normalizedMetadataValue(unit.version)

        var slotCodeToMaterial: [String: String] = [:]
        var typeCodeToMaterial: [String: String] = [:]
        for entry in box.sameMaterial {
            let trimmedName = entry.materialName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { continue }
            typeCodeToMaterial[entry.materialCode] = trimmedName
            for code in entry.slotCodes {
                slotCodeToMaterial[code] = trimmedName
            }
        }

        let slots = (0..<4).map { index -> ExternalCFSSlot in
            let slotCode = slotCodes[index]
            let rawColor = unit.colorValue?[safe: index]
            let rawMaterialCode = unit.materialType?[safe: index]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVendor = unit.vender?[safe: index]

            let colorHex = normalizeColorHex(rawColor)
            let isEmptyMaterial = rawMaterialCode == nil
                || rawMaterialCode == ""
                || rawMaterialCode == "-1"
                || rawMaterialCode?.lowercased() == "none"

            if colorHex == nil && isEmptyMaterial {
                return ExternalCFSSlot(slotIndex: index, isPresent: false)
            }

            let material: String?
            if let mappedBySlot = slotCodeToMaterial[slotCode] {
                material = mappedBySlot
            } else if let code = rawMaterialCode, let mappedByType = typeCodeToMaterial[code] {
                material = mappedByType
            } else if let code = rawMaterialCode, !isEmptyMaterial, code.contains(where: \.isLetter) {
                material = code
            } else {
                material = nil
            }

            return ExternalCFSSlot(
                slotIndex: index,
                isPresent: true,
                material: material,
                colorHex: colorHex,
                vendor: normalizedVendor(rawVendor),
                rfid: nil
            )
        }

        return .verified(
            CFSBoxTelemetry(
                isConnected: true,
                temperatureCelsius: temperature,
                humidityPercent: humidity,
                firmwareVersion: firmware,
                slots: slots
            )
        )
    }

    static func inferColorName(for hex: String) -> String {
        guard let target = rgbComponents(from: hex) else { return "自定义色" }
        var candidates: [(name: String, hex: String)] = FilamentColorPreset.classic
            .filter { $0.id != "transparent" }
            .map { ($0.name, $0.hex) }
        candidates.append(("青色", "#26EEEE"))

        var bestName = "自定义色"
        var bestDistance = Int.max
        for candidate in candidates {
            guard let rgb = rgbComponents(from: candidate.hex) else { continue }
            let dr = target.r - rgb.r
            let dg = target.g - rgb.g
            let db = target.b - rgb.b
            let dist = dr * dr + dg * dg + db * db
            if dist < bestDistance {
                bestDistance = dist
                bestName = candidate.name
            }
        }
        return bestName
    }

    static func colorDistanceSquared(_ hexA: String, _ hexB: String) -> Int? {
        guard let a = rgbComponents(from: hexA),
              let b = rgbComponents(from: hexB)
        else { return nil }
        let dr = a.r - b.r
        let dg = a.g - b.g
        let db = a.b - b.b
        return dr * dr + dg * dg + db * db
    }

    private static func rgbComponents(from hex: String) -> (r: Int, g: Int, b: Int)? {
        guard let normalized = normalizeColorHex(hex) else { return nil }
        let digits = String(normalized.dropFirst())
        guard let value = Int(digits, radix: 16) else { return nil }
        return ((value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF)
    }

    private static func normalizedMetadataValue(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              trimmed != "-1",
              trimmed.lowercased() != "none"
        else { return nil }
        return trimmed
    }

    private static func normalizedVendor(_ raw: String?) -> String? {
        guard let base = normalizedMetadataValue(raw),
              base.lowercased() != "unknown"
        else { return nil }
        return base
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

struct MoonrakerHistoryListResponse: Decodable, Sendable {
    struct Result: Decodable, Sendable {
        let count: Int?
        let jobs: [MoonrakerHistoryJobDTO]
    }
    let result: Result
}

struct MoonrakerHistoryJobDTO: Decodable, Equatable, Sendable {
    let jobID: String
    let filename: String
    let status: String
    let startTime: Double
    let endTime: Double?
    let printDuration: Double?
    let filamentUsedMM: Double?

    enum CodingKeys: String, CodingKey {
        case jobID = "job_id"
        case filename
        case status
        case startTime = "start_time"
        case endTime = "end_time"
        case printDuration = "print_duration"
        case filamentUsedMM = "filament_used"
    }
}

enum K2HistoryJobMapper {
    static func mapCompletedOrTerminalStatus(_ raw: String) -> PrintJobStatus? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "in_progress", "printing", "paused":
            return nil
        case "completed":
            return .complete
        case "cancelled", "canceled":
            return .cancelled
        case "error", "klippy_shutdown", "klippy_disconnect", "interrupted", "server_exit":
            return .error
        default:
            return .unknown
        }
    }

    static func cleanDisplayFilename(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "K2 打印任务" }
        let last = trimmed.split(separator: "/").last.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let last, !last.isEmpty {
            return last
        }
        return trimmed
    }
}
