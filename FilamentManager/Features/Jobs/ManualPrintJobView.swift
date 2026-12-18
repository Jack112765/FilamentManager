import SwiftUI

struct ManualPrintJobView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ManualPrintJobDraft
    @State private var allocationModel: FilamentAllocationEditorModel
    @State private var errorMessage: String?

    let spools: [FilamentSpoolModel]
    let slotNamesBySpoolID: [UUID: String]
    let submit: (ManualPrintJobDraft, FilamentAllocationEditorState, ManualPrintJobIntent) throws -> Void

    init(
        draft: ManualPrintJobDraft = ManualPrintJobDraft(),
        spools: [FilamentSpoolModel],
        slotNamesBySpoolID: [UUID: String] = [:],
        submit: @escaping (
            ManualPrintJobDraft,
            FilamentAllocationEditorState,
            ManualPrintJobIntent
        ) throws -> Void
    ) {
        _draft = State(initialValue: draft)
        _allocationModel = State(initialValue: FilamentAllocationEditorModel())
        self.spools = spools
        self.slotNamesBySpoolID = slotNamesBySpoolID
        self.submit = submit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务信息") {
                    TextField("任务名称", text: $draft.filename)
                        .accessibilityIdentifier("manual-job-name")
                    Picker("结果", selection: $draft.status) {
                        Text("已完成").tag(PrintJobStatus.complete)
                        Text("已取消").tag(PrintJobStatus.cancelled)
                        Text("失败").tag(PrintJobStatus.error)
                        Text("无法确定").tag(PrintJobStatus.unknown)
                    }
                    .accessibilityIdentifier("manual-job-status")
                    DatePicker(
                        "任务时间",
                        selection: $draft.occurredAt,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .accessibilityIdentifier("manual-job-time")
                    DecimalField("任务总用量（g，可选）", text: $draft.estimatedWeightText)
                        .accessibilityIdentifier("manual-job-total-weight")
                }

                Section("耗材关联") {
                    FilamentAllocationEditor(
                        model: allocationModel,
                        spools: spools,
                        referenceTotalG: draft.estimatedWeightG,
                        referenceTotalLabel: "任务总用量",
                        slotNamesBySpoolID: slotNamesBySpoolID
                    )
                }

                Section {
                    Button {
                        commit(.savePending)
                    } label: {
                        Label("保存为待确认", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canSave)
                    .accessibilityIdentifier("save-manual-job")

                    Button {
                        commit(.confirmDeduction)
                    } label: {
                        Label("添加并扣减", systemImage: "checkmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canConfirm)
                    .accessibilityIdentifier("confirm-manual-job")

                    Text("每卷克数分别填写，不要求合计等于任务总用量。暂存只保留填写完整的耗材行，不会扣减库存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("手动添加任务")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .scrollDismissesKeyboard(.interactively)
            .keyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert(
                "无法添加任务",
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
        draft.isValid
    }

    private var canConfirm: Bool {
        guard draft.isValid, allocationModel.state.isReadyForConfirmation else { return false }
        return allocationModel.state.completeAllocations.allSatisfy { allocation in
            spools.first(where: { $0.id == allocation.spoolID })?.remainingWeightG ?? -1
                >= allocation.weightG
        }
    }

    private func commit(_ intent: ManualPrintJobIntent) {
        do {
            try submit(draft, allocationModel.state, intent)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
