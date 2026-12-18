import CryptoKit
import Foundation
import Vision

struct ScreenshotTaskDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceFingerprint: String
    var filename: String
    var status: PrintJobStatus
    var startedAt: Date
    var endedAt: Date?
    var printDurationSeconds: Double
    var estimatedWeightText: String
    let recognizedText: String

    init(
        id: UUID = UUID(),
        sourceFingerprint: String,
        filename: String,
        status: PrintJobStatus,
        startedAt: Date,
        endedAt: Date?,
        printDurationSeconds: Double,
        estimatedWeightText: String,
        recognizedText: String
    ) {
        self.id = id
        self.sourceFingerprint = sourceFingerprint
        self.filename = filename
        self.status = status
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.printDurationSeconds = printDurationSeconds
        self.estimatedWeightText = estimatedWeightText
        self.recognizedText = recognizedText
    }

    var estimatedWeightG: Decimal? {
        guard let value = DecimalFormatting.parseInput(estimatedWeightText),
              value >= 0
        else { return nil }
        return value
    }
}

struct FilamentAllocationDraft: Identifiable, Equatable, Sendable {
    let id: UUID
    var spoolID: UUID?
    var weightText: String

    init(id: UUID = UUID(), spoolID: UUID? = nil, weightText: String = "") {
        self.id = id
        self.spoolID = spoolID
        self.weightText = weightText
    }

    var weightG: Decimal? {
        guard let value = DecimalFormatting.parseInput(weightText),
              value > 0
        else { return nil }
        return value
    }

    var isComplete: Bool {
        spoolID != nil && weightG != nil
    }

    func allocation(slotIndex: Int) -> FilamentAllocation? {
        guard let spoolID, let weightG else { return nil }
        return FilamentAllocation(slotIndex: slotIndex, spoolID: spoolID, weightG: weightG)
    }
}

struct ScreenshotTaskSubmission: Equatable, Sendable {
    var draft: ScreenshotTaskDraft
    var colorMode: PrintColorMode
    var allocations: [FilamentAllocationDraft]

    init(
        draft: ScreenshotTaskDraft,
        colorMode: PrintColorMode = .single,
        allocations: [FilamentAllocationDraft] = [FilamentAllocationDraft()]
    ) {
        self.draft = draft
        self.colorMode = colorMode
        self.allocations = allocations
    }
}

enum ScreenshotTaskImportIntent: Sendable {
    case savePending
    case confirmDeduction
}

enum ScreenshotTaskParser {
    static func parse(
        lines rawLines: [String],
        fingerprint: String,
        now: Date
    ) -> [ScreenshotTaskDraft] {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return [] }

        let files = lines.enumerated().compactMap { index, line -> (Int, String)? in
            guard let filename = filename(in: line) else { return nil }
            return (index, filename)
        }

        if files.isEmpty {
            return [makeDraft(
                lines: lines,
                explicitFilename: nil,
                sourceFingerprint: "\(fingerprint):0",
                now: now
            )]
        }

        let prefix = Array(lines[..<files[0].0])
        let metadataComesFirst = containsTaskMetadata(prefix)
        return files.enumerated().map { ordinal, file in
            let context: [String]
            if metadataComesFirst {
                let start = ordinal == 0 ? 0 : files[ordinal - 1].0 + 1
                context = Array(lines[start...file.0])
            } else {
                let end = ordinal + 1 < files.count ? files[ordinal + 1].0 : lines.count
                context = Array(lines[file.0..<end])
            }
            return makeDraft(
                lines: context,
                explicitFilename: file.1,
                sourceFingerprint: "\(fingerprint):\(ordinal)",
                now: now
            )
        }
    }

    private static func makeDraft(
        lines: [String],
        explicitFilename: String?,
        sourceFingerprint: String,
        now: Date
    ) -> ScreenshotTaskDraft {
        let status = status(in: lines)
        let startedAt = date(in: lines, fallback: now)
        let duration = duration(in: lines)
        let endedAt: Date? = switch status {
        case .complete, .cancelled, .error:
            duration > 0 ? startedAt.addingTimeInterval(duration) : startedAt
        case .printing, .unknown:
            nil
        }
        return ScreenshotTaskDraft(
            sourceFingerprint: sourceFingerprint,
            filename: explicitFilename ?? fallbackFilename(in: lines),
            status: status,
            startedAt: startedAt,
            endedAt: endedAt,
            printDurationSeconds: duration,
            estimatedWeightText: weightText(in: lines) ?? "",
            recognizedText: lines.joined(separator: "\n")
        )
    }

    private static func filename(in line: String) -> String? {
        let extensions = [".gcode", ".3mf"]
        guard let extensionRange = extensions.compactMap({
            line.range(of: $0, options: [.caseInsensitive])
        })
            .min(by: { $0.lowerBound < $1.lowerBound })
        else { return nil }
        var candidate = String(line[..<extensionRange.upperBound])
        if let separator = candidate.lastIndex(where: { $0 == ":" || $0 == "：" }) {
            candidate = String(candidate[candidate.index(after: separator)...])
        }
        let prefixes = ["文件名", "模型名称", "任务名称", "模型", "任务", "file name", "filename"]
        for prefix in prefixes where candidate.lowercased().hasPrefix(prefix.lowercased()) {
            candidate.removeFirst(prefix.count)
            break
        }
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return candidate.isEmpty ? nil : candidate
    }

    private static func fallbackFilename(in lines: [String]) -> String {
        let ignored = [
            "打印详情", "打印记录", "打印历史", "历史记录", "我的打印", "创想云", "creality",
            "已完成", "打印完成", "已取消", "打印失败", "完成", "取消", "失败"
        ]
        for line in lines {
            let lowered = line.lowercased()
            guard !ignored.contains(where: { lowered == $0.lowercased() }),
                  !lowered.contains("耗材"),
                  !lowered.contains("时长"),
                  !lowered.contains("duration"),
                  dateCandidate(in: line) == nil,
                  line.count >= 2,
                  line.count <= 120
            else { continue }
            var candidate = line
            if let separator = candidate.firstIndex(where: { $0 == ":" || $0 == "：" }) {
                let prefix = String(candidate[..<separator])
                if ["模型名称", "任务名称", "名称", "model", "name"].contains(where: {
                    prefix.lowercased().contains($0.lowercased())
                }) {
                    candidate = String(candidate[candidate.index(after: separator)...])
                }
            }
            candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidate.isEmpty { return candidate }
        }
        return "截图导入任务"
    }

    private static func status(in lines: [String]) -> PrintJobStatus {
        let text = lines.joined(separator: " ").lowercased()
        if containsAny(text, ["已取消", "取消打印", "cancelled", "canceled"]) { return .cancelled }
        if containsAny(text, ["打印失败", "失败", "错误", "异常", "failed", "failure", "error"]) {
            return .error
        }
        if containsAny(text, ["已完成", "打印完成", "打印成功", "成功完成", "completed", "success", "succeeded"]) {
            return .complete
        }
        // 截图无法持续跟踪进行中的任务，因此不把瞬时状态当成实时打印任务。
        return .unknown
    }

    private static func date(in lines: [String], fallback: Date) -> Date {
        guard let candidate = lines.compactMap(dateCandidate(in:)).first else { return fallback }
        var normalized = candidate
            .replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        normalized = normalized.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = Calendar.current.timeZone
        formatter.isLenient = true
        for format in ["yyyy-M-d H:mm:ss", "yyyy-M-d H:mm"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: normalized) { return date }
        }
        return fallback
    }

    private static func dateCandidate(in line: String) -> String? {
        firstMatch(
            in: line,
            pattern: #"(20\d{2}\s*(?:[-/.年])\s*\d{1,2}\s*(?:[-/.月])\s*\d{1,2}\s*日?\s+\d{1,2}:\d{2}(?::\d{2})?)"#
        )
    }

    private static let groupedNumberPattern = #"(?<![\d.,])(\d{1,3}(?:[.,]\d{3})+(?:[.,]\d+)?|\d+(?:[.,]\d+)?)"#

    private static func duration(in lines: [String]) -> Double {
        let text = lines.joined(separator: " ").lowercased()
        let hours = doubleMatch(
            in: text,
            pattern: "\(groupedNumberPattern)\\s*(?:小时|小時|hours?|hrs?|h)"
        ) ?? 0
        let minutes = doubleMatch(
            in: text,
            pattern: "\(groupedNumberPattern)\\s*(?:分钟|分鐘|minutes?|mins?|min|m)(?:\\b|$)"
        ) ?? 0
        let seconds = doubleMatch(
            in: text,
            pattern: "\(groupedNumberPattern)\\s*(?:秒钟|秒鐘|秒|seconds?|secs?|sec|s)(?:\\b|$)"
        ) ?? 0
        let total = hours * 3_600 + minutes * 60 + seconds
        if total > 0 { return total }

        for line in lines where containsAny(line.lowercased(), ["时长", "duration", "用时"]) {
            guard let value = firstMatch(
                in: line,
                pattern: #"(\d{1,2}:\d{2}(?::\d{2})?)"#
            ) else { continue }
            let parts = value.split(separator: ":").compactMap { Double($0) }
            if parts.count == 3 { return parts[0] * 3_600 + parts[1] * 60 + parts[2] }
            if parts.count == 2 { return parts[0] * 3_600 + parts[1] * 60 }
        }
        return 0
    }

    private static func weightText(in lines: [String]) -> String? {
        let preferred = lines.filter {
            containsAny($0.lowercased(), ["耗材", "用量", "重量", "filament", "weight"])
        }
        for line in preferred + lines {
            if let kilograms = decimalMatch(
                in: line,
                pattern: "\(groupedNumberPattern)\\s*(?:kg|千克|公斤)"
            ) {
                return DecimalFormatting.plainString(kilograms * 1_000)
            }
            if let grams = decimalMatch(
                in: line,
                pattern: "\(groupedNumberPattern)\\s*(?:g|克)(?:\\b|$)"
            ) {
                return DecimalFormatting.plainString(grams)
            }
        }
        return nil
    }

    private static func decimalMatch(in text: String, pattern: String) -> Decimal? {
        guard let match = firstMatch(in: text, pattern: pattern) else { return nil }
        return DecimalFormatting.parseInput(match)
    }

    private static func doubleMatch(in text: String, pattern: String) -> Double? {
        decimalMatch(in: text, pattern: pattern).map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let result = expression.firstMatch(in: text, range: range),
              result.numberOfRanges > 1,
              let resultRange = Range(result.range(at: 1), in: text)
        else { return nil }
        return String(text[resultRange])
    }

    private static func containsAny(_ text: String, _ candidates: [String]) -> Bool {
        candidates.contains { text.contains($0) }
    }

    private static func containsTaskMetadata(_ lines: [String]) -> Bool {
        status(in: lines) != .unknown
            || weightText(in: lines) != nil
            || duration(in: lines) > 0
            || lines.contains(where: { dateCandidate(in: $0) != nil })
    }
}

enum ScreenshotImageFingerprint {
    static func make(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

enum ScreenshotTextRecognizer {
    static func recognize(data: Data) async throws -> [String] {
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        request.usesLanguageCorrection = true
        let observations = try await request.perform(on: data).sorted { left, right in
            let leftOrigin = left.boundingBox.origin
            let rightOrigin = right.boundingBox.origin
            if abs(leftOrigin.y - rightOrigin.y) > 0.02 {
                return leftOrigin.y > rightOrigin.y
            }
            return leftOrigin.x < rightOrigin.x
        }
        let lines = observations.map(\.transcript)
        guard !lines.isEmpty else { throw ScreenshotImportError.noRecognizedText }
        return lines
    }
}

@MainActor
final class ScreenshotTaskImportService {
    private static let screenshotPrinterID = UUID(uuidString: "4C1D6973-55D0-42EA-9506-4502D53C92CD")!
    private let jobs: JobRepository

    init(jobs: JobRepository) {
        self.jobs = jobs
    }

    func importDrafts(_ drafts: [ScreenshotTaskDraft]) throws {
        for draft in drafts {
            let filename = draft.filename.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !filename.isEmpty else { throw ScreenshotImportError.missingFilename }
            let externalKey = "screenshot:\(draft.sourceFingerprint)"
            guard try jobs.job(externalKey: externalKey) == nil else { continue }
            let job = try upsertJob(for: draft, colorMode: .single)
            if let weight = draft.estimatedWeightG {
                try jobs.addUsage(
                    jobID: job.id,
                    slotIndex: -1,
                    spoolID: nil,
                    estimatedWeightG: weight,
                    state: .pending
                )
            }
        }
    }

    func importSubmissions(
        _ submissions: [ScreenshotTaskSubmission],
        intent: ScreenshotTaskImportIntent
    ) throws {
        var prepared: [(submission: ScreenshotTaskSubmission, allocations: [FilamentAllocation])] = []
        prepared.reserveCapacity(submissions.count)

        for submission in submissions {
            let filename = submission.draft.filename.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !filename.isEmpty else { throw ScreenshotImportError.missingFilename }
            let allocations = submission.allocations.enumerated().compactMap { index, draft in
                draft.allocation(slotIndex: index)
            }
            if intent == .confirmDeduction {
                guard allocations.count == submission.allocations.count else {
                    throw ScreenshotImportError.incompleteAllocation
                }
            }
            prepared.append((submission, allocations))
        }

        if intent == .confirmDeduction {
            try jobs.validateBatchAllocations(
                prepared.map { item in
                    (
                        externalKey: "screenshot:\(item.submission.draft.sourceFingerprint)",
                        mode: item.submission.colorMode,
                        allocations: item.allocations
                    )
                }
            )
        }

        for item in prepared {
            let job = try upsertJob(for: item.submission.draft, colorMode: item.submission.colorMode)
            switch intent {
            case .savePending:
                try jobs.savePendingAllocations(
                    jobID: job.id,
                    mode: item.submission.colorMode,
                    allocations: item.allocations
                )
            case .confirmDeduction:
                try jobs.confirmAllocations(
                    jobID: job.id,
                    mode: item.submission.colorMode,
                    allocations: item.allocations
                )
            }
        }
    }

    private func upsertJob(
        for draft: ScreenshotTaskDraft,
        colorMode: PrintColorMode
    ) throws -> PrintJobModel {
        let filename = draft.filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !filename.isEmpty else { throw ScreenshotImportError.missingFilename }
        let externalKey = "screenshot:\(draft.sourceFingerprint)"
        let jobID = StableUUID.make(namespace: "screenshot-job", value: externalKey)
        let operationID = StableUUID.make(namespace: "screenshot-job-create", value: externalKey)
        let endedAt: Date? = switch draft.status {
        case .complete, .cancelled, .error:
            draft.printDurationSeconds > 0
                ? draft.startedAt.addingTimeInterval(draft.printDurationSeconds)
                : draft.startedAt
        case .printing, .unknown:
            nil
        }
        return try jobs.upsertJob(
            PrintJobDraft(
                printerID: Self.screenshotPrinterID,
                externalJobKey: externalKey,
                filename: filename,
                status: draft.status,
                startedAt: draft.startedAt,
                endedAt: endedAt,
                printDurationSeconds: draft.printDurationSeconds,
                totalFilamentLengthMM: nil,
                totalEstimatedWeightG: draft.estimatedWeightG,
                importState: .pendingConfirmation,
                colorMode: colorMode
            ),
            id: jobID,
            operationID: operationID
        )
    }
}

enum ScreenshotImportError: Error, LocalizedError {
    case noRecognizedText
    case missingFilename
    case unreadableImage
    case incompleteAllocation

    var errorDescription: String? {
        switch self {
        case .noRecognizedText:
            "没有识别到文字，请选择清晰的任务详情截图。"
        case .missingFilename:
            "任务名称不能为空。"
        case .unreadableImage:
            "无法读取所选图片，请重新选择。"
        case .incompleteAllocation:
            "请为每一行选择耗材卷并填写大于 0 克的用量。"
        }
    }
}
