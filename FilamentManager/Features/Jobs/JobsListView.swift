import PhotosUI
import SwiftUI

struct JobsListView: View {
    @State private var viewModel: JobsViewModel
    @State private var selectedJob: PrintJobModel?
    @State private var inspectingJob: PrintJobModel?
    @State private var pendingReopenJob: PrintJobModel?
    @State private var selectedScreenshotItems: [PhotosPickerItem] = []
    @State private var screenshotDrafts: [ScreenshotTaskDraft] = []
    @State private var isRecognizingScreenshots = false
    @State private var recognitionStatus = ""
    @State private var recognitionWarning: String?
    @State private var recognitionTask: Task<Void, Never>?
    @State private var screenshotReviewPayload: ScreenshotReviewPayload?
    @State private var manualJobDraft: ManualPrintJobDraft?
    @State private var confirmingIgnoreAll = false
    @State private var screenshotErrorMessage: String?
    @State private var didShowUITestReview = false
    private let dependencies: AppDependencies
    private let syncCoordinator: LANSyncCoordinator
    private let screenshotImporter: ScreenshotTaskImportService
    private let manualJobEntryService: ManualPrintJobEntryService

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        syncCoordinator = dependencies.syncCoordinator
        screenshotImporter = ScreenshotTaskImportService(jobs: dependencies.jobRepository)
        manualJobEntryService = ManualPrintJobEntryService(jobs: dependencies.jobRepository)
        _viewModel = State(
            initialValue: JobsViewModel(
                jobs: dependencies.jobRepository,
                inventory: dependencies.inventoryRepository,
                slots: dependencies.cfsSlotService,
                printerController: dependencies.printerController
            )
        )
    }

    var body: some View {
        List {
            if !viewModel.jobs.isEmpty, let summary = viewModel.lastSyncSummary {
                Section {
                    Label(summary, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
            }

            if let current = viewModel.currentJob {
                Section("正在打印") {
                    JobRow(
                        job: current,
                        usages: viewModel.usages(for: current.id),
                        spoolsByID: viewModel.spoolsByID,
                        slotNamesBySpoolID: viewModel.slotNamesBySpoolID
                    )
                }
            }

            if !viewModel.pendingJobs.isEmpty {
                Section {
                    ForEach(viewModel.pendingJobs) { job in
                        Button {
                            selectedJob = job
                        } label: {
                            JobRow(
                                job: job,
                                usages: viewModel.usages(for: job.id),
                                spoolsByID: viewModel.spoolsByID,
                                slotNamesBySpoolID: viewModel.slotNamesBySpoolID,
                                showsDisclosureIndicator: true
                            )
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                ignoreJob(job.id)
                            } label: {
                                Label("忽略", systemImage: "eye.slash")
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("待确认（\(viewModel.pendingJobs.count)）")
                        Spacer()
                        if viewModel.pendingJobs.count >= 2 {
                            Button("全部忽略", role: .destructive) {
                                confirmingIgnoreAll = true
                            }
                            .font(.caption)
                            .textCase(nil)
                        }
                    }
                }
            }

            if !viewModel.recentJobs.isEmpty {
                Section("最近任务") {
                    ForEach(viewModel.recentJobs) { job in
                        let hasAppliedUsage = viewModel.usages(for: job.id).contains {
                            $0.spoolID != nil && $0.deductionState == .applied
                        }
                        Button {
                            inspectingJob = job
                        } label: {
                            JobRow(
                                job: job,
                                usages: viewModel.usages(for: job.id),
                                spoolsByID: viewModel.spoolsByID,
                                slotNamesBySpoolID: viewModel.slotNamesBySpoolID,
                                showsDisclosureIndicator: true
                            )
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button {
                                revertJob(job.id)
                            } label: {
                                Label(
                                    hasAppliedUsage ? "撤销扣减" : "恢复待确认",
                                    systemImage: hasAppliedUsage ? "arrow.uturn.backward" : "arrow.uturn.backward.circle"
                                )
                            }
                            .tint(.orange)
                        }
                    }
                }
            }
        }
        .overlay {
            if isRecognizingScreenshots || viewModel.isSyncingK2Jobs {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(viewModel.isSyncingK2Jobs ? "正在从 K2 同步打印记录…" : recognitionStatus)
                        .font(.callout)
                }
                .padding(24)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
            } else if viewModel.jobs.isEmpty {
                ContentUnavailableView {
                    Label("没有打印记录", systemImage: "photo.badge.plus")
                } description: {
                    Text("点击右上角“添加任务”，可以导入截图或手动添加记录。")
                } actions: {
                    Button {
                        triggerK2JobSync()
                    } label: {
                        Label("同步 K2 打印任务", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(viewModel.isSyncingK2Jobs)
                }
            }
        }
        .navigationTitle("任务")
        .toolbar {
#if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    triggerK2JobSync()
                } label: {
                    Label("同步 K2", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(viewModel.isSyncingK2Jobs || isRecognizingScreenshots)
                .accessibilityIdentifier("sync-k2-jobs")
            }
#else
            ToolbarItem(placement: .secondaryAction) {
                Button {
                    triggerK2JobSync()
                } label: {
                    Label("同步 K2 任务", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(viewModel.isSyncingK2Jobs || isRecognizingScreenshots)
                .accessibilityIdentifier("sync-k2-jobs")
            }
#endif

            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        triggerK2JobSync()
                    } label: {
                        Label("同步 K2 打印任务", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(viewModel.isSyncingK2Jobs)

                    Button {
                        manualJobDraft = ManualPrintJobDraft()
                    } label: {
                        Label("手动添加任务", systemImage: "square.and.pencil")
                    }
                    .accessibilityIdentifier("manual-job-entry")

                    PhotosPicker(
                        selection: $selectedScreenshotItems,
                        maxSelectionCount: 20,
                        matching: .images
                    ) {
                        Label("导入任务截图", systemImage: "photo.badge.plus")
                    }
                    .disabled(isRecognizingScreenshots)
                    .accessibilityIdentifier("import-task-screenshot")
                } label: {
                    Label("添加任务", systemImage: "plus")
                }
                .accessibilityIdentifier("task-actions")
            }
        }
        .sheet(item: $selectedJob) { job in
            JobConfirmationView(
                job: job,
                spools: viewModel.spools,
                initialState: viewModel.allocationState(for: job),
                slotNamesBySpoolID: viewModel.slotNamesBySpoolID,
                savePending: {
                    try viewModel.savePending(jobID: job.id, state: $0)
                    dependencies.notifyLocalDataChanged()
                },
                confirm: {
                    try viewModel.confirm(jobID: job.id, state: $0)
                    dependencies.notifyLocalDataChanged()
                },
                ignore: {
                    try viewModel.ignorePending(jobID: job.id)
                    dependencies.notifyLocalDataChanged()
                }
            )
        }
        .sheet(item: $inspectingJob, onDismiss: {
            if let jobToReopen = pendingReopenJob {
                pendingReopenJob = nil
                selectedJob = jobToReopen
            }
        }) { job in
            ConfirmedJobDetailView(
                job: job,
                usages: viewModel.usages(for: job.id),
                spoolsByID: viewModel.spoolsByID,
                slotNamesBySpoolID: viewModel.slotNamesBySpoolID,
                revertAndReopen: { reopen in
                    try viewModel.revertConfirmed(jobID: job.id)
                    dependencies.notifyLocalDataChanged()
                    if reopen {
                        pendingReopenJob = job
                    }
                }
            )
        }
        .sheet(item: $screenshotReviewPayload, onDismiss: clearScreenshotSelection) { payload in
            ScreenshotTaskReviewView(
                drafts: payload.drafts,
                spools: viewModel.spools,
                warningMessage: payload.warningMessage,
                slotNamesBySpoolID: viewModel.slotNamesBySpoolID
            ) { submissions, intent in
                try screenshotImporter.importSubmissions(submissions, intent: intent)
                viewModel.refresh()
                dependencies.notifyLocalDataChanged()
            }
        }
        .sheet(item: $manualJobDraft) { draft in
            ManualPrintJobView(
                draft: draft,
                spools: viewModel.spools,
                slotNamesBySpoolID: viewModel.slotNamesBySpoolID
            ) { draft, state, intent in
                try manualJobEntryService.submit(
                    draft: draft,
                    allocationState: state,
                    intent: intent
                )
                viewModel.refresh()
                dependencies.notifyLocalDataChanged()
            }
        }
        .onAppear {
            viewModel.refresh()
            showUITestReviewIfRequested()
        }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
        .onChange(of: dependencies.localDataRevision) { _, _ in viewModel.refresh() }
        .onChange(of: selectedScreenshotItems) { _, items in
            guard !items.isEmpty else { return }
            recognitionTask?.cancel()
            recognitionTask = Task { await recognizeScreenshots(items) }
        }
        .onDisappear { recognitionTask?.cancel() }
        .alert(
            "无法导入截图",
            isPresented: Binding(
                get: { screenshotErrorMessage != nil },
                set: { if !$0 { screenshotErrorMessage = nil } }
            )
        ) {
            Button("好") { screenshotErrorMessage = nil }
        } message: {
            Text(screenshotErrorMessage ?? "")
        }
        .alert(
            "无法读取任务",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("好") { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .confirmationDialog(
            "忽略全部待确认任务？",
            isPresented: $confirmingIgnoreAll,
            titleVisibility: .visible
        ) {
            Button("全部忽略（不扣减库存）", role: .destructive) {
                do {
                    _ = try viewModel.ignoreAllPending()
                    dependencies.notifyLocalDataChanged()
                } catch {
                    viewModel.errorMessage = error.localizedDescription
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这会把所有待确认任务标记为已处理，不会扣减任何耗材库存。")
        }
    }

    private func triggerK2JobSync() {
        Task {
            let succeeded = await viewModel.syncFromK2()
            if succeeded {
                dependencies.notifyLocalDataChanged()
            }
        }
    }

    private func ignoreJob(_ jobID: UUID) {
        do {
            try viewModel.ignorePending(jobID: jobID)
            dependencies.notifyLocalDataChanged()
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func revertJob(_ jobID: UUID) {
        do {
            try viewModel.revertConfirmed(jobID: jobID)
            dependencies.notifyLocalDataChanged()
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    private func recognizeScreenshots(_ items: [PhotosPickerItem]) async {
        isRecognizingScreenshots = true
        screenshotDrafts = []
        recognitionWarning = nil
        defer { isRecognizingScreenshots = false }
        var collectedDrafts: [ScreenshotTaskDraft] = []
        var failedCount = 0
        for (index, item) in items.enumerated() {
            do {
                try Task.checkCancellation()
                recognitionStatus = "正在本机识别 \(index + 1)/\(items.count)"
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    throw ScreenshotImportError.unreadableImage
                }
                let fingerprint = ScreenshotImageFingerprint.make(for: data)
                let lines = try await ScreenshotTextRecognizer.recognize(data: data)
                collectedDrafts.append(contentsOf: ScreenshotTaskParser.parse(
                    lines: lines,
                    fingerprint: fingerprint,
                    now: .now
                ))
            } catch is CancellationError {
                clearScreenshotSelection()
                return
            } catch {
                failedCount += 1
            }
        }
        guard !collectedDrafts.isEmpty else {
            screenshotErrorMessage = ScreenshotImportError.noRecognizedText.localizedDescription
            clearScreenshotSelection()
            return
        }
        screenshotDrafts = collectedDrafts
        if failedCount > 0 {
            recognitionWarning = "有 \(failedCount) 张图片无法读取或未识别到文字，已保留其余结果。"
        }
        screenshotReviewPayload = ScreenshotReviewPayload(
            drafts: collectedDrafts,
            warningMessage: recognitionWarning
        )
    }

    private func clearScreenshotSelection() {
        selectedScreenshotItems = []
        screenshotDrafts = []
        screenshotReviewPayload = nil
        recognitionWarning = nil
        recognitionTask = nil
        recognitionStatus = ""
    }

    private func showUITestReviewIfRequested() {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-ui-testing-screenshot-review"),
              !didShowUITestReview
        else { return }
        didShowUITestReview = true
        screenshotDrafts = [
            ScreenshotTaskDraft(
                sourceFingerprint: "ui-test-screenshot:0",
                filename: "彩色测试.gcode",
                status: .complete,
                startedAt: .now,
                endedAt: .now,
                printDurationSeconds: 600,
                estimatedWeightText: "25",
                recognizedText: "彩色测试.gcode\n已完成\n耗材 25g"
            )
        ]
        Task { @MainActor in
            await Task.yield()
            screenshotReviewPayload = ScreenshotReviewPayload(
                drafts: screenshotDrafts,
                warningMessage: nil
            )
        }
#endif
    }
}

private struct ScreenshotReviewPayload: Identifiable {
    let id = UUID()
    let drafts: [ScreenshotTaskDraft]
    let warningMessage: String?
}

private struct JobRow: View {
    let job: PrintJobModel
    let usages: [JobFilamentUsageModel]
    let spoolsByID: [UUID: FilamentSpoolModel]
    let slotNamesBySpoolID: [UUID: String]
    var showsDisclosureIndicator: Bool = false

    var body: some View {
        HStack {
            Image(systemName: symbol)
                .foregroundStyle(color)
                .frame(width: 28)
            VStack(alignment: .leading) {
                Text(job.filename.isEmpty ? "未命名任务" : job.filename)
                    .font(.headline)
                Text(job.startedAt, format: .dateTime.month().day().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let allocationSummary {
                    Text(allocationSummary)
                        .font(.caption)
                        .foregroundStyle(job.importState == .pendingConfirmation ? .orange : .secondary)
                }
            }
            Spacer()
            HStack(spacing: 4) {
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if showsDisclosureIndicator {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch job.status {
        case .printing: "printer.fill"
        case .complete: "checkmark.circle.fill"
        case .cancelled: "xmark.circle"
        case .error: "exclamationmark.triangle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    private var color: Color {
        switch job.status {
        case .printing: .blue
        case .complete: .green
        case .cancelled, .unknown: .secondary
        case .error: .red
        }
    }

    private var statusText: String {
        if job.importState == .pendingConfirmation { return "待确认" }
        switch job.status {
        case .printing: return "打印中"
        case .complete: return "已完成"
        case .cancelled: return "已取消"
        case .error: return "失败"
        case .unknown: return "未知"
        }
    }

    private var allocationSummary: String? {
        if job.status == .printing && job.importState != .pendingConfirmation {
            return nil
        }
        let linked = usages.filter { $0.spoolID != nil }
        if job.importState == .pendingConfirmation {
            guard !linked.isEmpty else {
                if let estimated = job.totalEstimatedWeightG, estimated > 0 {
                    return "预估 \(DecimalFormatting.plainString(estimated)) g · 点击选择耗材并扣减"
                }
                return "未关联耗材 · 点击选择耗材并扣减"
            }
            return "已暂存 \(linked.count) 卷 · 点击确认扣减"
        }
        let applied = linked.filter { $0.deductionState == .applied }
        guard !applied.isEmpty else { return "已忽略 · 未扣减库存" }
        if applied.count == 1,
           let usage = applied.first,
           let spoolID = usage.spoolID,
           let spool = spoolsByID[spoolID] {
            let slotPrefix = slotNamesBySpoolID[spoolID].map { "[\($0)] " } ?? ""
            let weight = usage.confirmedWeightG ?? 0
            return "已扣减 · \(slotPrefix)\(spool.colorName) \(spool.materialType.rawValue) · \(DecimalFormatting.plainString(weight)) g"
        }
        let total = applied.compactMap(\.confirmedWeightG).reduce(0, +)
        return "已扣减 \(applied.count) 卷 · 共 \(DecimalFormatting.plainString(total)) g"
    }
}
