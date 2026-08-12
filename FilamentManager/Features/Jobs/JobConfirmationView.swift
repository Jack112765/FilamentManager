import SwiftUI

struct JobConfirmationView: View {
    let job: PrintJobModel
    let spools: [FilamentSpoolModel]
    let savePending: (FilamentAllocationEditorState) throws -> Void
    let confirm: (FilamentAllocationEditorState) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var editorModel: FilamentAllocationEditorModel
    @State private var errorMessage: String?

    init(
        job: PrintJobModel,
        spools: [FilamentSpoolModel],
        initialState: FilamentAllocationEditorState,
        savePending: @escaping (FilamentAllocationEditorState) throws -> Void,
        confirm: @escaping (FilamentAllocationEditorState) throws -> Void
    ) {
        self.job = job
        self.spools = spools
        self.savePending = savePending
        self.confirm = confirm
        _editorModel = State(initialValue: FilamentAllocationEditorModel(state: initialState))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务") {
                    LabeledContent("文件", value: job.filename)
                    LabeledContent(
                        "截图识别总量",
                        value: job.totalEstimatedWeightG.map {
                            "\(NSDecimalNumber(decimal: $0).stringValue) g"
                        } ?? "不可用"
                    )
                }

                Section("确认实际用量") {
                    FilamentAllocationEditor(
                        model: editorModel,
                        spools: spools,
                        referenceTotalG: job.totalEstimatedWeightG
                    )
                }

                Section {
                    Button {
                        commitConfirmation()
                    } label: {
                        Label("确认并扣减库存", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(!editorModel.state.isReadyForConfirmation)
                    .accessibilityIdentifier("confirm-job-allocations")

                    Text("只有确认后才会修改库存。每卷克数独立填写，不要求合计等于截图总量。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置任务耗材")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commitPending() }
                        .accessibilityIdentifier("save-job-allocations")
                }
            }
            .alert(
                "无法保存",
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

    private func commitPending() {
        do {
            try savePending(editorModel.state)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func commitConfirmation() {
        do {
            try confirm(editorModel.state)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
