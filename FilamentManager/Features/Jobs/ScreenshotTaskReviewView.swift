import SwiftUI

struct ScreenshotTaskReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [ScreenshotTaskDraft]
    @State private var errorMessage: String?
    let warningMessage: String?
    let importTasks: ([ScreenshotTaskDraft]) throws -> Void

    init(
        drafts: [ScreenshotTaskDraft],
        warningMessage: String? = nil,
        importTasks: @escaping ([ScreenshotTaskDraft]) throws -> Void
    ) {
        _drafts = State(initialValue: drafts)
        self.warningMessage = warningMessage
        self.importTasks = importTasks
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("文字识别在本机完成，原图不会上传。", systemImage: "iphone.and.arrow.forward")
                    Text("请核对结果。导入只会生成待确认记录，不会立即扣减库存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let warningMessage {
                    Section {
                        Label(warningMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }

                ForEach(drafts.indices, id: \.self) { index in
                    Section("任务 \(index + 1)") {
                        TextField("任务名称", text: $drafts[index].filename)
                            .accessibilityIdentifier("screenshot-task-name-\(index)")
                        Picker("结果", selection: $drafts[index].status) {
                            Text("已完成").tag(PrintJobStatus.complete)
                            Text("已取消").tag(PrintJobStatus.cancelled)
                            Text("失败").tag(PrintJobStatus.error)
                            Text("无法确定").tag(PrintJobStatus.unknown)
                        }
                        DatePicker(
                            "任务时间",
                            selection: $drafts[index].startedAt,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        DecimalField("耗材用量（g，可选）", text: $drafts[index].estimatedWeightText)
                            .accessibilityIdentifier("screenshot-task-weight-\(index)")
                        if drafts[index].printDurationSeconds > 0 {
                            LabeledContent(
                                "识别的打印时长",
                                value: durationText(drafts[index].printDurationSeconds)
                            )
                        }
                        DisclosureGroup("查看识别文字") {
                            Text(drafts[index].recognizedText)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }

                Section {
                    Text("导入后请打开“待确认”任务，选择真正使用的那卷耗材并确认克数，届时才会扣减。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("核对截图任务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入 \(drafts.count) 条") { commit() }
                        .disabled(!canImport)
                        .accessibilityIdentifier("confirm-screenshot-import")
                }
            }
            .alert(
                "无法导入",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
#if os(macOS)
        .frame(minWidth: 520, minHeight: 620)
#endif
    }

    private var canImport: Bool {
        !drafts.isEmpty && drafts.allSatisfy {
            let weightText = $0.estimatedWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
            return !$0.filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (weightText.isEmpty || $0.estimatedWeightG != nil)
        }
    }

    private func durationText(_ seconds: Double) -> String {
        let totalMinutes = Int(seconds / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
        if totalMinutes > 0 { return "\(totalMinutes) 分钟" }
        return "\(Int(seconds)) 秒"
    }

    private func commit() {
        do {
            try importTasks(drafts)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
