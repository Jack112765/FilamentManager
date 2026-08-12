import SwiftUI

struct JobsListView: View {
    @State private var viewModel: JobsViewModel
    @State private var selectedJob: PrintJobModel?
    private let syncCoordinator: LANSyncCoordinator

    init(dependencies: AppDependencies) {
        syncCoordinator = dependencies.syncCoordinator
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
            if viewModel.jobs.isEmpty {
                ContentUnavailableView(
                    "没有打印记录",
                    systemImage: "printer",
                    description: Text("Mac 连接 K2 后会在此显示任务。")
                )
            }
        }
        .navigationTitle("任务")
        .sheet(item: $selectedJob) { job in
            JobConfirmationView(job: job, spools: viewModel.spools) { spoolID, weight in
                try viewModel.confirm(jobID: job.id, spoolID: spoolID, actualWeightG: weight)
            }
        }
        .onAppear { viewModel.refresh() }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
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
