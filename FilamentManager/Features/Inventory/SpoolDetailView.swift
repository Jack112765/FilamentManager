import SwiftUI

struct SpoolDetailView: View {
    let spool: FilamentSpoolModel
    var slotName: String? = nil
    let edit: () -> Void
    let calibrate: () -> Void
    var markDepleted: () -> Void = {}
    let archive: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDeplete = false
    @State private var confirmArchive = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SpoolRow(spool: spool, slotName: slotName)
                }
                Section("耗材") {
                    LabeledContent("状态", value: spool.status.displayName)
                    LabeledContent("品牌", value: spool.brand)
                    LabeledContent("系列", value: spool.productLine.isEmpty ? "—" : spool.productLine)
                    LabeledContent("材质", value: spool.materialType.rawValue)
                    LabeledContent("颜色", value: spool.colorName)
                    LabeledContent("直径", value: DecimalFormatting.plainDoubleString(spool.diameterMM) + " mm")
                    LabeledContent("密度", value: DecimalFormatting.plainDoubleString(spool.densityGPerCM3) + " g/cm³")
                    Button("编辑资料", action: edit)
                }
                Section("重量") {
                    LabeledContent("标称净重", value: "\(DecimalFormatting.plainString(spool.nominalNetWeightG)) g")
                    LabeledContent("当前剩余", value: "\(DecimalFormatting.plainString(spool.remainingWeightG)) g")
                    if let empty = spool.emptySpoolWeightG {
                        LabeledContent("空卷重量", value: "\(DecimalFormatting.plainString(empty)) g")
                    }
                    Button("称重校准", action: calibrate)
                }
                if !spool.lotNumber.isEmpty || !spool.notes.isEmpty {
                    Section("批次与备注") {
                        if !spool.lotNumber.isEmpty {
                            LabeledContent("批次", value: spool.lotNumber)
                        }
                        if !spool.notes.isEmpty {
                            LabeledContent("备注", value: spool.notes)
                        }
                    }
                }
                Section {
                    if spool.status == .empty {
                        Text("该耗材已注销为“已耗尽”（记录仍保留在数据库中）。如需恢复余量，可使用上方“称重校准”或“编辑资料”。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        Button {
                            confirmDeplete = true
                        } label: {
                            Label("用完注销（标记为耗尽）", systemImage: "tray.and.arrow.down")
                        }
                        .accessibilityIdentifier("mark-spool-depleted")
                        Text("保留数据库记录与历史任务扣减明细，将剩余量归零并标记为“已耗尽”，同时自动解除 CFS 槽位绑定。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button("归档耗材", role: .destructive) { confirmArchive = true }
                    Text("归档后记录将保留在数据库但从库存列表中隐藏。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(spool.colorName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog("将这卷耗材注销为已耗尽？", isPresented: $confirmDeplete) {
                Button("确认标记为已耗尽", action: markDepleted)
            } message: {
                Text("不会删除数据库记录，而是将状态标记为“已耗尽”并将剩余重量归零。")
            }
            .confirmationDialog("归档这卷耗材？", isPresented: $confirmArchive) {
                Button("归档", role: .destructive, action: archive)
            } message: {
                Text("归档后不会出现在可用库存和 CFS 绑定列表中。")
            }
        }
#if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
#endif
    }
}
