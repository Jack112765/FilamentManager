import SwiftUI

struct SpoolDetailView: View {
    let spool: FilamentSpoolModel
    let edit: () -> Void
    let calibrate: () -> Void
    let archive: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var confirmArchive = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SpoolRow(spool: spool, slotName: nil)
                }
                Section("耗材") {
                    LabeledContent("品牌", value: spool.brand)
                    LabeledContent("系列", value: spool.productLine.isEmpty ? "—" : spool.productLine)
                    LabeledContent("材质", value: spool.materialType.rawValue)
                    LabeledContent("颜色", value: spool.colorName)
                    LabeledContent("直径", value: spool.diameterMM.formatted() + " mm")
                    LabeledContent("密度", value: spool.densityGPerCM3.formatted() + " g/cm³")
                    Button("编辑资料", action: edit)
                }
                Section("重量") {
                    LabeledContent("标称净重", value: "\(spool.nominalWeightMG / 1_000) g")
                    LabeledContent("当前剩余", value: "\(spool.remainingWeightMG / 1_000) g")
                    if let empty = spool.emptySpoolWeightMG {
                        LabeledContent("空卷重量", value: "\(empty / 1_000) g")
                    }
                    Button("称重校准", action: calibrate)
                }
                Section {
                    Button("归档耗材", role: .destructive) { confirmArchive = true }
                }
            }
            .navigationTitle(spool.colorName)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .confirmationDialog("归档这卷耗材？", isPresented: $confirmArchive) {
                Button("归档", role: .destructive, action: archive)
            } message: {
                Text("归档后不会出现在可用库存和 CFS 绑定列表中。")
            }
        }
        .frame(minWidth: 380, minHeight: 480)
    }
}
