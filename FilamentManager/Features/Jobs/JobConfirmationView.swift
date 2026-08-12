import SwiftUI

struct JobConfirmationView: View {
    let job: PrintJobModel
    let spools: [FilamentSpoolModel]
    let confirm: (UUID, Decimal) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedSpoolID: UUID?
    @State private var weightText = ""
    @State private var errorMessage: String?

    private var weight: Decimal? {
        guard let value = Decimal(string: weightText), value >= 0 else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务") {
                    LabeledContent("文件", value: job.filename)
                    LabeledContent(
                        "估算总用量",
                        value: job.totalEstimatedWeightG?.formatted(.number) ?? "不可用"
                    )
                }
                Section("确认实际用量") {
                    Picker("使用的耗材", selection: $selectedSpoolID) {
                        Text("请选择").tag(nil as UUID?)
                        ForEach(spools) { spool in
                            Text("\(spool.brand) · \(spool.colorName) · \(spool.remainingWeightMG / 1_000) g")
                                .tag(spool.id as UUID?)
                        }
                    }
                    DecimalField("实际用量（g）", text: $weightText)
                }
                Text("失败、取消或缺少分槽数据的任务不会自动扣减；只有你确认后才会修改库存。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("确认打印用量")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认扣减") { commit() }
                        .disabled(selectedSpoolID == nil || weight == nil)
                }
            }
            .alert("无法确认", isPresented: .constant(errorMessage != nil)) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .frame(minWidth: 380, minHeight: 420)
        .onAppear {
            guard weightText.isEmpty, let estimated = job.totalEstimatedWeightG else { return }
            weightText = NSDecimalNumber(decimal: estimated).stringValue
        }
    }

    private func commit() {
        guard let selectedSpoolID, let weight else { return }
        do {
            try confirm(selectedSpoolID, weight)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
