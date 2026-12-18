import SwiftUI

struct SlotBindingSheet: View {
    let slot: CFSSlotDisplay
    let spools: [FilamentSpoolModel]
    let assign: (UUID) throws -> Void
    let unassign: () throws -> Void
    var createAndAssign: ((ExternalCFSSlot, String, Decimal) throws -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var replacementSpool: FilamentSpoolModel?
    @State private var detectedBrand = "Creality"
    @State private var detectedWeightText = "1000"
    @State private var showingCreateFromDetected = false

    var body: some View {
        NavigationStack {
            List {
                if let ext = slot.externalSlot, ext.isPresent {
                    Section("打印机实时检测") {
                        HStack(spacing: 10) {
                            if let hex = ext.colorHex {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(.secondary.opacity(0.3)))
                            }
                            let colorName = ext.colorHex.map(K2CFSParser.inferColorName(for:)) ?? "未知颜色"
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(ext.material ?? "未知材质") · \(colorName)")
                                    .font(.headline)
                                if let hex = ext.colorHex {
                                    Text(hex)
                                        .font(.caption.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        if let suggested = slot.suggestedSpool {
                            Button {
                                perform { try assign(suggested.id) }
                            } label: {
                                Label(
                                    "一键绑定推荐：\(suggested.brand) · \(suggested.colorName)",
                                    systemImage: "wand.and.stars"
                                )
                            }
                        }

                        if let createAndAssign {
                            DisclosureGroup("按检测结果新建库存卷并绑定", isExpanded: $showingCreateFromDetected) {
                                TextField("品牌", text: $detectedBrand)
                                DecimalField("标称净重（g）", text: $detectedWeightText)
                                Button("创建并绑定到此槽位") {
                                    let weight = DecimalFormatting.parseInput(detectedWeightText) ?? 1_000
                                    perform { try createAndAssign(ext, detectedBrand, weight) }
                                }
                            }
                        }
                    }
                }

                if slot.spool != nil {
                    Section {
                        Button("解除当前绑定", role: .destructive) {
                            perform(unassign)
                        }
                    }
                }
                Section("选择库存卷") {
                    ForEach(spools) { spool in
                        Button {
                            if let current = slot.spool, current.id != spool.id {
                                replacementSpool = spool
                            } else {
                                perform { try assign(spool.id) }
                            }
                        } label: {
                            SpoolRow(
                                spool: spool,
                                slotName: spool.id == slot.spool?.id ? slot.name : nil
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("\(slot.name) 槽位")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .alert(
                "绑定失败",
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
                "更换 \(slot.name) 中的耗材？",
                isPresented: Binding(
                    get: { replacementSpool != nil },
                    set: { if !$0 { replacementSpool = nil } }
                ),
                titleVisibility: .visible
            ) {
                if let replacementSpool {
                    Button("确认更换") {
                        perform { try assign(replacementSpool.id) }
                    }
                }
                Button("取消", role: .cancel) { replacementSpool = nil }
            } message: {
                Text("当前绑定将被替换，同一卷耗材也会从其他槽位解除绑定。")
            }
        }
#if os(macOS)
        .frame(minWidth: 380, minHeight: 480)
#endif
    }

    private func perform(_ action: () throws -> Void) {
        do {
            try action()
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
