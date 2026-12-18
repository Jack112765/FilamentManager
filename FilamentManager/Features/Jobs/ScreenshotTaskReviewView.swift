import SwiftUI

struct ScreenshotTaskReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var submissions: [ScreenshotTaskSubmission]
    @State private var editorModels: [FilamentAllocationEditorModel]
    @State private var errorMessage: String?
    let warningMessage: String?
    let spools: [FilamentSpoolModel]
    let slotNamesBySpoolID: [UUID: String]
    let importTasks: ([ScreenshotTaskSubmission], ScreenshotTaskImportIntent) throws -> Void

    init(
        drafts: [ScreenshotTaskDraft],
        spools: [FilamentSpoolModel],
        warningMessage: String? = nil,
        slotNamesBySpoolID: [UUID: String] = [:],
        importTasks: @escaping ([ScreenshotTaskSubmission], ScreenshotTaskImportIntent) throws -> Void
    ) {
        _submissions = State(initialValue: drafts.map { ScreenshotTaskSubmission(draft: $0) })
        _editorModels = State(initialValue: drafts.map { _ in FilamentAllocationEditorModel() })
        self.spools = spools
        self.warningMessage = warningMessage
        self.slotNamesBySpoolID = slotNamesBySpoolID
        self.importTasks = importTasks
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label("文字识别在本机完成，原图不会上传。", systemImage: "iphone.and.arrow.forward")
                    Text("请核对任务，并选择真正使用的耗材卷。可以先保存，也可以直接确认扣减。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let warningMessage {
                    Section {
                        Label(warningMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }

                ForEach(submissions.indices, id: \.self) { index in
                    Section("任务 \(index + 1)") {
                        TextField("任务名称", text: $submissions[index].draft.filename)
                            .accessibilityIdentifier("screenshot-task-name-\(index)")
                        Picker("结果", selection: $submissions[index].draft.status) {
                            Text("已完成").tag(PrintJobStatus.complete)
                            Text("已取消").tag(PrintJobStatus.cancelled)
                            Text("失败").tag(PrintJobStatus.error)
                            Text("无法确定").tag(PrintJobStatus.unknown)
                        }
                        DatePicker(
                            "任务时间",
                            selection: $submissions[index].draft.startedAt,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        DecimalField("截图总用量（g，可选）", text: $submissions[index].draft.estimatedWeightText)
                            .accessibilityIdentifier("screenshot-task-weight-\(index)")
                        if submissions[index].draft.printDurationSeconds > 0 {
                            LabeledContent(
                                "识别的打印时长",
                                value: durationText(submissions[index].draft.printDurationSeconds)
                            )
                        }
                        DisclosureGroup("查看识别文字") {
                            Text(submissions[index].draft.recognizedText)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    Section("任务 \(index + 1) · 耗材关联") {
                        FilamentAllocationEditor(
                            model: editorModels[index],
                            spools: spools,
                            referenceTotalG: submissions[index].draft.estimatedWeightG,
                            slotNamesBySpoolID: slotNamesBySpoolID
                        )
                    }
                }

                Section {
                    if let exceededInventoryWarning {
                        Label(exceededInventoryWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Button {
                        commit(.savePending)
                    } label: {
                        Label("保存为待确认", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canSave)
                    .accessibilityIdentifier("save-screenshot-import")

                    Button {
                        commit(.confirmDeduction)
                    } label: {
                        Label("导入并确认扣减", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canConfirm)
                    .accessibilityIdentifier("confirm-screenshot-deduction")

                    Text("每卷克数分别填写，不要求合计等于截图识别总量。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("核对截图任务")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .keyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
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

    private var canSave: Bool {
        !submissions.isEmpty && submissions.allSatisfy {
            let weightText = $0.draft.estimatedWeightText.trimmingCharacters(in: .whitespacesAndNewlines)
            return !$0.draft.filename.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && (weightText.isEmpty || $0.draft.estimatedWeightG != nil)
        }
    }

    private var exceededInventoryWarning: String? {
        var totalBySpoolID: [UUID: Decimal] = [:]
        for model in editorModels {
            for allocation in model.state.completeAllocations {
                totalBySpoolID[allocation.spoolID, default: 0] += allocation.weightG
            }
        }
        for (spoolID, totalWeight) in totalBySpoolID {
            let remaining = spools.first(where: { $0.id == spoolID })?.remainingWeightG ?? -1
            if totalWeight > remaining {
                return "所选任务累计耗材用量超出库存剩余量，请调整后再确认扣减。"
            }
        }
        return nil
    }

    private var canConfirm: Bool {
        canSave
            && editorModels.allSatisfy(\.state.isReadyForConfirmation)
            && exceededInventoryWarning == nil
    }

    private func durationText(_ seconds: Double) -> String {
        let totalMinutes = Int(seconds / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 { return "\(hours) 小时 \(minutes) 分钟" }
        if totalMinutes > 0 { return "\(totalMinutes) 分钟" }
        return "\(Int(seconds)) 秒"
    }

    private func commit(_ intent: ScreenshotTaskImportIntent) {
        do {
            let prepared = submissions.indices.map { index in
                var submission = submissions[index]
                submission.colorMode = editorModels[index].state.mode
                submission.allocations = editorModels[index].state.rows
                return submission
            }
            try importTasks(prepared, intent)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
