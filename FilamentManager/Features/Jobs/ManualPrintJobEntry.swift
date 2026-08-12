import Foundation

struct ManualPrintJobDraft: Identifiable, Equatable, Sendable {
    let submissionID: UUID
    var filename: String
    var status: PrintJobStatus
    var occurredAt: Date
    var estimatedWeightText: String

    init(
        submissionID: UUID = UUID(),
        filename: String = "",
        status: PrintJobStatus = .complete,
        occurredAt: Date = .now,
        estimatedWeightText: String = ""
    ) {
        self.submissionID = submissionID
        self.filename = filename
        self.status = status
        self.occurredAt = occurredAt
        self.estimatedWeightText = estimatedWeightText
    }

    var id: UUID { submissionID }

    var trimmedFilename: String {
        filename.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var estimatedWeightG: Decimal? {
        let normalized = estimatedWeightText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value >= 0
        else { return nil }
        return value
    }

    var hasValidEstimatedWeight: Bool {
        estimatedWeightText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || estimatedWeightG != nil
    }

    var isValid: Bool {
        !trimmedFilename.isEmpty && hasValidEstimatedWeight
    }
}

enum ManualPrintJobIntent: Sendable {
    case savePending
    case confirmDeduction
}

enum ManualPrintJobEntryError: Error, LocalizedError, Equatable {
    case invalidDraft
    case incompleteAllocation

    var errorDescription: String? {
        switch self {
        case .invalidDraft:
            "请填写任务名称，并检查可选的总耗材用量。"
        case .incompleteAllocation:
            "请为每种颜色选择耗材卷并填写大于 0 克的用量。"
        }
    }
}

@MainActor
final class ManualPrintJobEntryService {
    private static let manualPrinterID = StableUUID.make(
        namespace: "manual-printer",
        value: "local-manual-entry"
    )

    private let jobs: JobRepository

    init(jobs: JobRepository) {
        self.jobs = jobs
    }

    @discardableResult
    func submit(
        draft: ManualPrintJobDraft,
        allocationState: FilamentAllocationEditorState,
        intent: ManualPrintJobIntent
    ) throws -> PrintJobModel {
        guard draft.isValid else { throw ManualPrintJobEntryError.invalidDraft }

        let submissionValue = draft.submissionID.uuidString.lowercased()
        let externalJobKey = "manual:\(submissionValue)"
        let existingJob = try jobs.job(externalKey: externalJobKey)
        let allocations = allocationState.completeAllocations
        if intent == .confirmDeduction, !allocationState.isReadyForConfirmation {
            throw ManualPrintJobEntryError.incompleteAllocation
        }

        let jobDraft = PrintJobDraft(
            printerID: Self.manualPrinterID,
            externalJobKey: externalJobKey,
            filename: draft.trimmedFilename,
            status: draft.status,
            startedAt: draft.occurredAt,
            endedAt: Self.endedAt(status: draft.status, occurredAt: draft.occurredAt),
            printDurationSeconds: 0,
            totalFilamentLengthMM: nil,
            totalEstimatedWeightG: draft.estimatedWeightG,
            importState: .pendingConfirmation,
            colorMode: allocationState.mode
        )
        let job = try jobs.upsertJob(
            jobDraft,
            id: StableUUID.make(namespace: "manual-print-job", value: submissionValue),
            operationID: StableUUID.make(namespace: "manual-print-job-create", value: submissionValue)
        )

        switch intent {
        case .savePending:
            try jobs.savePendingAllocations(
                jobID: job.id,
                mode: allocationState.mode,
                allocations: allocations
            )
        case .confirmDeduction:
            do {
                try jobs.confirmAllocations(
                    jobID: job.id,
                    mode: allocationState.mode,
                    allocations: allocations
                )
            } catch {
                if existingJob == nil {
                    try jobs.removeUnconfirmedManualJob(jobID: job.id)
                }
                throw error
            }
        }

        return job
    }

    private static func endedAt(status: PrintJobStatus, occurredAt: Date) -> Date? {
        switch status {
        case .complete, .cancelled, .error:
            occurredAt
        case .printing, .unknown:
            nil
        }
    }
}
