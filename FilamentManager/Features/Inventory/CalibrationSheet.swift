import SwiftUI

private enum CalibrationMode: String, CaseIterable, Identifiable {
    case net
    case total
    var id: String { rawValue }
}

struct CalibrationSheet: View {
    let spool: FilamentSpoolModel
    let save: (Decimal) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = CalibrationMode.net
    @State private var measuredText = ""
    @State private var errorMessage: String?
    @State private var confirmSave = false

    private var enteredWeight: Decimal? { DecimalFormatting.parseInput(measuredText) }
    private var netWeight: Decimal? {
        guard let enteredWeight else { return nil }
        if mode == .net { return enteredWeight }
        guard let empty = spool.emptySpoolWeightG else { return nil }
        return try? InventoryRules.netFilamentWeight(
            measuredTotalWeightG: enteredWeight,
            emptySpoolWeightG: empty
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("录入方式", selection: $mode) {
                    Text("净料重量").tag(CalibrationMode.net)
                    Text("含卷总重量").tag(CalibrationMode.total)
                }
                .pickerStyle(.segmented)

                DecimalField(
                    mode == .net ? "净料重量（g）" : "称得总重量（g）",
                    text: $measuredText
                )
                .accessibilityIdentifier("calibration-weight")

                if mode == .total {
                    LabeledContent(
                        "空卷重量",
                        value: spool.emptySpoolWeightG.map(DecimalFormatting.plainString) ?? "未设置"
                    )
                }

                if let netWeight {
                    let delta = netWeight - spool.remainingWeightG
                    let deltaPrefix = delta > 0 ? "+" : ""
                    Section("确认变化") {
                        LabeledContent("原剩余", value: DecimalFormatting.plainString(spool.remainingWeightG) + " g")
                        LabeledContent("新剩余", value: DecimalFormatting.plainString(netWeight) + " g")
                        LabeledContent(
                            "差额",
                            value: "\(deltaPrefix)\(DecimalFormatting.plainString(delta)) g"
                        )
                        if netWeight > spool.nominalNetWeightG {
                            Label("新重量高于标称净重，请确认称重值。", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                    }
                }
            }
            .navigationTitle("称重校准")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit() }
                        .disabled(netWeight.map { $0 < 0 } ?? true)
                        .accessibilityIdentifier("save-calibration")
                }
            }
            .alert(
                "无法校准",
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button("好") { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
            .confirmationDialog(
                "确认更新剩余重量？",
                isPresented: $confirmSave,
                titleVisibility: .visible
            ) {
                Button("确认保存", action: saveConfirmed)
                Button("取消", role: .cancel) {}
            } message: {
                Text("这会把当前剩余量校准为 \(netWeight.map(DecimalFormatting.plainString) ?? "—") 克。")
            }
        }
#if os(macOS)
        .frame(minWidth: 360, minHeight: 360)
#endif
    }

    private func commit() {
        confirmSave = true
    }

    private func saveConfirmed() {
        guard let netWeight else { return }
        do {
            try save(netWeight)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
