import CryptoKit
import Foundation
import Observation

@MainActor
@Observable
final class PrintJobImportCoordinator {
    private let printerID: UUID
    private let jobs: JobRepository
    private let inventory: InventoryRepository
    private let slots: CFSSlotService
    private var streamTask: Task<Void, Never>?
    private var currentStart: Date?
    private var currentKey: String?
    private var currentFilename: String?
    private var capturedSlotSpoolIDs: [Int: UUID]?

    var currentSnapshot: PrinterSnapshot?
    var lastError: String?

    init(
        printerID: UUID,
        jobs: JobRepository,
        inventory: InventoryRepository,
        slots: CFSSlotService
    ) {
        self.printerID = printerID
        self.jobs = jobs
        self.inventory = inventory
        self.slots = slots
    }

    func start(provider: any PrinterStatusProviding) {
        stop()
        streamTask = Task {
            do {
                let stream = await provider.statusUpdates()
                for try await snapshot in stream {
                    process(snapshot)
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
    }

    func process(_ snapshot: PrinterSnapshot) {
        currentSnapshot = snapshot
        do {
            switch snapshot.status {
            case .printing:
                try recordPrinting(snapshot)
            case .complete, .cancelled, .error:
                try finalize(snapshot)
            case .unknown:
                break
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func recordPrinting(_ snapshot: PrinterSnapshot) throws {
        if currentKey == nil || currentFilename != snapshot.filename {
            currentStart = snapshot.receivedAt
            currentFilename = snapshot.filename
            currentKey = Self.externalKey(
                printerID: printerID,
                filename: snapshot.filename,
                startedAt: snapshot.receivedAt
            )
            capturedSlotSpoolIDs = try captureStartBindings(for: snapshot)
        }
        guard let currentStart, let currentKey else { return }
        _ = try jobs.upsertJob(
            draft(
                snapshot: snapshot,
                key: currentKey,
                startedAt: currentStart,
                importState: .pendingConfirmation
            ),
            operationID: Self.operationID(for: currentKey + "-job-printing")
        )
    }

    private func finalize(_ snapshot: PrinterSnapshot) throws {
        let startedAt = currentStart
            ?? snapshot.receivedAt.addingTimeInterval(-snapshot.totalDurationSeconds)
        let key = currentKey ?? Self.externalKey(
            printerID: printerID,
            filename: snapshot.filename,
            startedAt: startedAt
        )
        if let existing = try jobs.job(externalKey: key),
           existing.importState == .automatic || existing.importState == .confirmed {
            return
        }

        let spools = try inventory.activeSpools()
        let bindingSnapshots: [SlotBindingSnapshot] = (capturedSlotSpoolIDs ?? [:]).compactMap {
            element -> SlotBindingSnapshot? in
            let (slotIndex, spoolID) = element
            guard let spool = spools.first(where: { $0.id == spoolID })
            else { return nil }
            return SlotBindingSnapshot(
                slotIndex: slotIndex,
                spoolID: spoolID,
                remainingWeightG: spool.remainingWeightG
            )
        }
        let totalWeight = try snapshot.filamentUsedMM.map {
            try FilamentMassCalculator.grams(
                lengthMM: $0,
                diameterMM: 1.75,
                densityGPerCM3: MaterialType.pla.defaultDensityGPerCM3
            )
        }
        let plan = PrintDeductionPlanner.plan(
            job: PrintableJob(
                status: snapshot.status,
                perSlotUsage: snapshot.verifiedPerSlotUsage,
                totalWeightG: totalWeight
            ),
            slotBindings: bindingSnapshots
        )
        let importState: ImportState
        switch plan {
        case .automatic:
            importState = .automatic
        case .pending:
            importState = .pendingConfirmation
        }
        let job = try jobs.upsertJob(
            draft(
                snapshot: snapshot,
                key: key,
                startedAt: startedAt,
                importState: importState,
                totalWeight: totalWeight
            ),
            operationID: Self.operationID(for: key + "-job-\(snapshot.status.rawValue)")
        )

        switch plan {
        case .automatic(let deductions):
            for deduction in deductions {
                try inventory.deduct(
                    id: deduction.spoolID,
                    weightG: deduction.weightG,
                    operationID: Self.operationID(
                        for: key + "-slot-\(deduction.slotIndex)"
                    )
                )
                try jobs.addUsage(
                    jobID: job.id,
                    slotIndex: deduction.slotIndex,
                    spoolID: deduction.spoolID,
                    estimatedWeightG: deduction.weightG,
                    state: .applied
                )
            }
        case .pending:
            if snapshot.verifiedPerSlotUsage.isEmpty {
                try jobs.addUsage(
                    jobID: job.id,
                    slotIndex: -1,
                    spoolID: nil,
                    estimatedWeightG: totalWeight,
                    state: .pending
                )
            } else {
                for usage in snapshot.verifiedPerSlotUsage {
                    try jobs.addUsage(
                        jobID: job.id,
                        slotIndex: usage.slotIndex,
                        spoolID: capturedSlotSpoolIDs?[usage.slotIndex],
                        estimatedWeightG: usage.weightG,
                        state: .pending
                    )
                }
            }
        }
        currentKey = nil
        currentStart = nil
        currentFilename = nil
        capturedSlotSpoolIDs = nil
    }

    private func captureStartBindings(for snapshot: PrinterSnapshot) throws -> [Int: UUID]? {
        let progressIsNearStart = snapshot.progress.map { $0 <= 0.02 } ?? true
        guard progressIsNearStart, snapshot.printDurationSeconds <= 5 else { return nil }

        return try slots.assignments().reduce(into: [:]) { result, assignment in
            if let spoolID = assignment.spoolID {
                result[assignment.slotIndex] = spoolID
            }
        }
    }

    private func draft(
        snapshot: PrinterSnapshot,
        key: String,
        startedAt: Date,
        importState: ImportState,
        totalWeight: Decimal? = nil
    ) -> PrintJobDraft {
        PrintJobDraft(
            printerID: printerID,
            externalJobKey: key,
            filename: snapshot.filename,
            status: snapshot.status,
            startedAt: startedAt,
            endedAt: snapshot.status == .printing ? nil : snapshot.receivedAt,
            printDurationSeconds: snapshot.printDurationSeconds,
            totalFilamentLengthMM: snapshot.filamentUsedMM,
            totalEstimatedWeightG: totalWeight,
            importState: importState
        )
    }

    private static func externalKey(
        printerID: UUID,
        filename: String,
        startedAt: Date
    ) -> String {
        let input = [
            printerID.uuidString.lowercased(),
            filename.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            ISO8601DateFormatter().string(from: startedAt)
        ].joined(separator: "\n")
        return SHA256.hash(data: Data(input.utf8)).map {
            String(format: "%02x", $0)
        }.joined()
    }

    private static func operationID(for input: String) -> UUID {
        let hex = SHA256.hash(data: Data(input.utf8)).prefix(16).map {
            String(format: "%02x", $0)
        }.joined()
        let value = "\(hex.prefix(8))-\(hex.dropFirst(8).prefix(4))-\(hex.dropFirst(12).prefix(4))-\(hex.dropFirst(16).prefix(4))-\(hex.dropFirst(20).prefix(12))"
        return UUID(uuidString: value)!
    }
}
