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
    @State private var isShowingScreenshotReview = false
    @State private var screenshotErrorMessage: String?
    private let syncCoordinator: LANSyncCoordinator
    private let screenshotImporter: ScreenshotTaskImportService

    init(dependencies: AppDependencies) {
        syncCoordinator = dependencies.syncCoordinator
        screenshotImporter = ScreenshotTaskImportService(jobs: dependencies.jobRepository)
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
                    JobRow(job: current)
                }
            }

            if !viewModel.pendingJobs.isEmpty {
                Section("待确认") {
                    ForEach(viewModel.pendingJobs) { job in
                        Button {
                            selectedJob = job
                        } label: {
                            JobRow(job: job)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !viewModel.recentJobs.isEmpty {
                Section("最近任务") {
                    ForEach(viewModel.recentJobs) { job in
                        JobRow(job: job)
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
                    description: Text("点击右上角“导入截图”，从打印任务详情中识别记录。")
                )
            }
        }
        .navigationTitle("任务")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                PhotosPicker(
                    selection: $selectedScreenshotItems,
                    maxSelectionCount: 20,
                    matching: .images
                ) {
                    Label("导入截图", systemImage: "photo.badge.plus")
                }
                .disabled(isRecognizingScreenshots)
                .accessibilityIdentifier("import-task-screenshot")
            }
        }
        .sheet(item: $selectedJob) { job in
            JobConfirmationView(job: job, spools: viewModel.spools) { spoolID, weight in
                try viewModel.confirm(jobID: job.id, spoolID: spoolID, actualWeightG: weight)
            }
        }
        .sheet(isPresented: $isShowingScreenshotReview, onDismiss: clearScreenshotSelection) {
            ScreenshotTaskReviewView(drafts: screenshotDrafts, warningMessage: recognitionWarning) { drafts in
                try screenshotImporter.importDrafts(drafts)
                viewModel.refresh()
            }
        }
        .onAppear { viewModel.refresh() }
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
        isShowingScreenshotReview = true
    }

    private func clearScreenshotSelection() {
        selectedScreenshotItems = []
        screenshotDrafts = []
        recognitionWarning = nil
        recognitionTask = nil
        recognitionStatus = ""
    }
}

private struct JobRow: View {
    let job: PrintJobModel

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
}
