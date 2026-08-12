import PhotosUI
import SwiftUI

struct JobsListView: View {
    @State private var viewModel: JobsViewModel
    @State private var selectedJob: PrintJobModel?
    @State private var selectedScreenshotItems: [PhotosPickerItem] = []
    @State private var screenshotDrafts: [ScreenshotTaskDraft] = []
    @State private var isRecognizingScreenshots = false
    @State private var recognitionStatus = ""
    @State private var recognitionWarning: String?
    @State private var recognitionTask: Task<Void, Never>?
    @State private var screenshotReviewPayload: ScreenshotReviewPayload?
    @State private var manualJobDraft: ManualPrintJobDraft?
    @State private var screenshotErrorMessage: String?
    @State private var didShowUITestReview = false
    private let syncCoordinator: LANSyncCoordinator
    private let screenshotImporter: ScreenshotTaskImportService
    private let manualJobEntryService: ManualPrintJobEntryService

    init(dependencies: AppDependencies) {
        syncCoordinator = dependencies.syncCoordinator
        screenshotImporter = ScreenshotTaskImportService(jobs: dependencies.jobRepository)
        manualJobEntryService = ManualPrintJobEntryService(jobs: dependencies.jobRepository)
        _viewModel = State(
            initialValue: JobsViewModel(
                jobs: dependencies.jobRepository,
                inventory: dependencies.inventoryRepository
            )
        )
    }

    var body: some View {
        List {
            if let current = viewModel.currentJob {
                Section("正在打印") {
                    JobRow(job: current, usages: viewModel.usages(for: current.id))
                }
            }

            if !viewModel.pendingJobs.isEmpty {
                Section("待确认") {
                    ForEach(viewModel.pendingJobs) { job in
                        Button {
                            selectedJob = job
                        } label: {
                            JobRow(job: job, usages: viewModel.usages(for: job.id))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !viewModel.recentJobs.isEmpty {
                Section("最近任务") {
                    ForEach(viewModel.recentJobs) { job in
                        JobRow(job: job, usages: viewModel.usages(for: job.id))
                    }
                }
            }
        }
        .overlay {
            if isRecognizingScreenshots {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(recognitionStatus)
                        .font(.callout)
                }
                .padding(24)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
            } else if viewModel.jobs.isEmpty {
                ContentUnavailableView(
                    "没有打印记录",
                    systemImage: "photo.badge.plus",
                    description: Text("点击右上角“添加任务”，可以导入截图或手动添加记录。")
                )
            }
        }
        .navigationTitle("任务")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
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
                savePending: { try viewModel.savePending(jobID: job.id, state: $0) },
                confirm: { try viewModel.confirm(jobID: job.id, state: $0) }
            )
        }
        .sheet(item: $screenshotReviewPayload, onDismiss: clearScreenshotSelection) { payload in
            ScreenshotTaskReviewView(
                drafts: payload.drafts,
                spools: viewModel.spools,
                warningMessage: payload.warningMessage
            ) { submissions, intent in
                try screenshotImporter.importSubmissions(submissions, intent: intent)
                viewModel.refresh()
            }
        }
        .sheet(item: $manualJobDraft) { draft in
            ManualPrintJobView(draft: draft, spools: viewModel.spools) { draft, state, intent in
                try manualJobEntryService.submit(
                    draft: draft,
                    allocationState: state,
                    intent: intent
                )
                viewModel.refresh()
            }
        }
        .onAppear {
            viewModel.refresh()
            showUITestReviewIfRequested()
        }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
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
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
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
        let linked = usages.filter { $0.spoolID != nil }
        if job.importState == .pendingConfirmation {
            guard !linked.isEmpty else { return "未关联耗材 · 点击设置" }
            return "已关联 \(linked.count) 卷 · 待确认扣减"
        }
        let applied = linked.filter { $0.deductionState == .applied }
        guard !applied.isEmpty else { return nil }
        let total = applied.compactMap(\.confirmedWeightG).reduce(0, +)
        return "已扣减 \(applied.count) 卷 · \(NSDecimalNumber(decimal: total).stringValue) g"
    }
}
