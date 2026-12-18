import Foundation

struct K2JobSyncSummary: Equatable, Sendable {
    let importedCount: Int
    let skippedExistingCount: Int
    let skippedActiveCount: Int

    var message: String {
        if importedCount > 0 {
            return "已从 K2 同步 \(importedCount) 条新任务到待确认列表"
        }
        if skippedActiveCount > 0 {
            return "暂无新完结任务（有 \(skippedActiveCount) 条任务正在打印中）"
        }
        return "最近打印记录均已同步，没有新任务"
    }
}

@MainActor
final class K2JobSyncService {
    private static let k2PrinterNamespaceID = StableUUID.make(
        namespace: "k2-printer",
        value: "lan-moonraker"
    )

    private let jobs: JobRepository

    init(jobs: JobRepository) {
        self.jobs = jobs
    }

    @discardableResult
    func importRemoteJobs(
        _ remoteJobs: [MoonrakerHistoryJobDTO],
        hostname: String?
    ) throws -> K2JobSyncSummary {
        let trimmedHost = hostname?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let hostKey = (trimmedHost?.isEmpty == false) ? trimmedHost! : "k2"

        var importedCount = 0
        var skippedExistingCount = 0
        var skippedActiveCount = 0

        for remote in remoteJobs {
            guard let mappedStatus = K2HistoryJobMapper.mapCompletedOrTerminalStatus(remote.status) else {
                skippedActiveCount += 1
                continue
            }

            let externalKey = "k2:\(hostKey):\(remote.jobID)"
            if try jobs.job(externalKey: externalKey) != nil {
                skippedExistingCount += 1
                continue
            }

            let displayFilename = K2HistoryJobMapper.cleanDisplayFilename(remote.filename)
            let startedAt = Date(timeIntervalSince1970: remote.startTime)
            let duration = max(0, remote.printDuration ?? 0)
            let endedAt = remote.endTime.map(Date.init(timeIntervalSince1970:))
                ?? (duration > 0 ? startedAt.addingTimeInterval(duration) : startedAt)
            let lengthMM = remote.filamentUsedMM.flatMap { $0 > 0 ? Decimal($0) : nil }
            let estimatedWeightG = remote.filamentUsedMM.flatMap {
                FilamentWeightEstimator.estimatedGrams(lengthMM: $0, filename: displayFilename)
            }

            _ = try jobs.upsertJob(
                PrintJobDraft(
                    printerID: Self.k2PrinterNamespaceID,
                    externalJobKey: externalKey,
                    filename: displayFilename,
                    status: mappedStatus,
                    startedAt: startedAt,
                    endedAt: endedAt,
                    printDurationSeconds: duration,
                    totalFilamentLengthMM: lengthMM,
                    totalEstimatedWeightG: estimatedWeightG,
                    importState: .pendingConfirmation,
                    colorMode: .single
                ),
                id: StableUUID.make(namespace: "k2-history-job", value: externalKey),
                operationID: StableUUID.make(namespace: "k2-history-job-create", value: externalKey)
            )
            importedCount += 1
        }

        return K2JobSyncSummary(
            importedCount: importedCount,
            skippedExistingCount: skippedExistingCount,
            skippedActiveCount: skippedActiveCount
        )
    }
}
