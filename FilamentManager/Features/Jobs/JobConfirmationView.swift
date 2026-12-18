import SwiftUI

struct JobConfirmationView: View {
    let job: PrintJobModel
    let spools: [FilamentSpoolModel]
    let slotNamesBySpoolID: [UUID: String]
    let savePending: (FilamentAllocationEditorState) throws -> Void
    let confirm: (FilamentAllocationEditorState) throws -> Void
    let ignore: (() throws -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var editorModel: FilamentAllocationEditorModel
    @State private var errorMessage: String?

    init(
        job: PrintJobModel,
        spools: [FilamentSpoolModel],
        initialState: FilamentAllocationEditorState,
        slotNamesBySpoolID: [UUID: String] = [:],
        savePending: @escaping (FilamentAllocationEditorState) throws -> Void,
        confirm: @escaping (FilamentAllocationEditorState) throws -> Void,
        ignore: (() throws -> Void)? = nil
    ) {
        self.job = job
        self.spools = spools
        self.slotNamesBySpoolID = slotNamesBySpoolID
        self.savePending = savePending
        self.confirm = confirm
        self.ignore = ignore
        _editorModel = State(initialValue: FilamentAllocationEditorModel(state: initialState))
    }

    private var isK2Job: Bool {
        job.externalJobKey.hasPrefix("k2:")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务") {
                    LabeledContent("文件", value: job.filename)
                    LabeledContent(
                        isK2Job ? "打印机估算用量" : "截图识别总量",
                        value: job.totalEstimatedWeightG.map {
                            "\(DecimalFormatting.plainString($0)) g"
                        } ?? "不可用"
                    )
                    if let lengthMM = job.totalFilamentLengthMM, lengthMM > 0 {
                        LabeledContent("实际挤出长度", value: String(format: "%.2f m", lengthMM / 1_000))
                    }
                }

                Section("确认实际用量") {
                    FilamentAllocationEditor(
                        model: editorModel,
                        spools: spools,
                        referenceTotalG: job.totalEstimatedWeightG,
                        referenceTotalLabel: isK2Job ? "打印机估算用量" : "截图识别总量",
                        slotNamesBySpoolID: slotNamesBySpoolID
                    )
                }

                Section {
                    if let exceededInventoryWarning {
                        Label(exceededInventoryWarning, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    } else if !editorModel.state.isReadyForConfirmation {
                        Label("请选择使用的耗材卷并填写大于 0 克的用量", systemImage: "info.circle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        commitConfirmation()
                    } label: {
                        Label("确认并扣减库存", systemImage: "checkmark.circle.fill")
                            .fontWeight(.semibold)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!canConfirm)
                    .accessibilityIdentifier("confirm-job-allocations")

                    Text("点击“确认并扣减库存”后才会修改库存；右上角“暂存”仅保存草稿，不扣减库存。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let ignore {
                    Section {
                        Button(role: .destructive) {
                            commitIgnore(ignore)
                        } label: {
                            Label("忽略此任务（不扣减库存）", systemImage: "eye.slash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("ignore-pending-job")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("设置任务耗材")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .keyboardDismissToolbar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("暂存") { commitPending() }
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

    private var exceededInventoryWarning: String? {
        for allocation in editorModel.state.completeAllocations {
            let remaining = spools.first(where: { $0.id == allocation.spoolID })?.remainingWeightG ?? -1
            if allocation.weightG > remaining {
                return "所选耗材卷剩余量不足（当前剩余 \(DecimalFormatting.plainString(max(0, remaining))) g），请调整用量后再扣减。"
            }
        }
        return nil
    }

    private var canConfirm: Bool {
        editorModel.state.isReadyForConfirmation && exceededInventoryWarning == nil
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

    private func commitIgnore(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ConfirmedJobDetailView: View {
    let job: PrintJobModel
    let usages: [JobFilamentUsageModel]
    let spoolsByID: [UUID: FilamentSpoolModel]
    let slotNamesBySpoolID: [UUID: String]
    let revertAndReopen: (Bool) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRevert = false
    @State private var errorMessage: String?

    private var appliedUsages: [JobFilamentUsageModel] {
        usages.filter { $0.spoolID != nil && $0.deductionState == .applied }
    }

    private var isK2Job: Bool {
        job.externalJobKey.hasPrefix("k2:")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务信息") {
                    LabeledContent("文件", value: job.filename.isEmpty ? "未命名任务" : job.filename)
                    LabeledContent("打印状态", value: statusText)
                    LabeledContent("开始时间") {
                        Text(job.startedAt, format: .dateTime.year().month().day().hour().minute())
                    }
                    if job.printDurationSeconds > 0 {
                        LabeledContent("打印时长", value: durationText(job.printDurationSeconds))
                    }
                    if let lengthMM = job.totalFilamentLengthMM, lengthMM > 0 {
                        LabeledContent("实际挤出长度", value: String(format: "%.2f m", lengthMM / 1_000))
                    }
                    if let estimated = job.totalEstimatedWeightG {
                        LabeledContent(
                            isK2Job ? "打印机估算用量" : "参考估算用量",
                            value: "\(DecimalFormatting.plainString(estimated)) g"
                        )
                    }
                }

                Section("耗材扣减记录") {
                    if appliedUsages.isEmpty {
                        Label("此任务已忽略，未扣减任何耗材库存。", systemImage: "eye.slash")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(appliedUsages) { usage in
                            usageRow(usage)
                        }
                        let total = appliedUsages.compactMap(\.confirmedWeightG).reduce(0, +)
                        LabeledContent("本次扣减合计", value: "\(DecimalFormatting.plainString(total)) g")
                            .fontWeight(.semibold)
                    }
                }

                Section {
                    if appliedUsages.isEmpty {
                        Button {
                            commitRevert(reopen: true)
                        } label: {
                            Label("恢复并设置耗材扣减", systemImage: "arrow.uturn.backward.circle")
                                .fontWeight(.semibold)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("reopen-ignored-job")
                    } else {
                        Button {
                            confirmingRevert = true
                        } label: {
                            Label("撤销本次扣减并重新设置", systemImage: "arrow.uturn.backward.circle")
                                .fontWeight(.semibold)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("revert-and-reopen-job")

                        Button(role: .destructive) {
                            commitRevert(reopen: false)
                        } label: {
                            Label("仅撤销扣减并移回待确认", systemImage: "arrow.uturn.backward")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("revert-job-only")

                        Text("撤销后会将本次扣减的克数退回对应耗材卷，同时保留之前的分配草稿方便修改。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("任务扣减详情")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog(
                "撤销这次耗材扣减？",
                isPresented: $confirmingRevert,
                titleVisibility: .visible
            ) {
                Button("撤销扣减并重新设置") {
                    commitRevert(reopen: true)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("系统会把已扣减的重量退回原耗材卷，并重新打开设置界面让你修改。")
            }
            .alert(
                "无法撤销",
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
        .frame(minWidth: 480, minHeight: 520)
#endif
    }

    @ViewBuilder
    private func usageRow(_ usage: JobFilamentUsageModel) -> some View {
        let spool = usage.spoolID.flatMap { spoolsByID[$0] }
        let slotPrefix = usage.spoolID.flatMap { slotNamesBySpoolID[$0] }.map { "[\($0)] " } ?? ""
        let deducted = usage.confirmedWeightG ?? usage.estimatedWeightG ?? 0

        HStack(spacing: 12) {
            Circle()
                .fill(Color(hex: spool?.colorHex ?? "#999999"))
                .frame(width: 14, height: 14)
                .overlay(Circle().stroke(.secondary.opacity(0.35)))

            VStack(alignment: .leading, spacing: 2) {
                if let spool {
                    Text("\(slotPrefix)\(spool.brand) · \(spool.materialType.rawValue) · \(spool.colorName)")
                        .font(.body)
                    Text("该卷当前剩余 \(DecimalFormatting.plainString(spool.remainingWeightG)) g")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("已删除或未知耗材卷")
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Text("-\(DecimalFormatting.plainString(deducted)) g")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
        }
    }

    private var statusText: String {
        switch job.status {
        case .printing: "打印中"
        case .complete: "已完成"
        case .cancelled: "已取消"
        case .error: "失败"
        case .unknown: "未知"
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

    private func commitRevert(reopen: Bool) {
        do {
            try revertAndReopen(reopen)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
