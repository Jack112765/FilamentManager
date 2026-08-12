import SwiftUI

struct SlotBindingSheet: View {
    let slot: CFSSlotDisplay
    let spools: [FilamentSpoolModel]
    let assign: (UUID) throws -> Void
    let unassign: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var errorMessage: String?
    @State private var replacementSpool: FilamentSpoolModel?

    var body: some View {
        NavigationStack {
            List {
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
            .alert("绑定失败", isPresented: .constant(errorMessage != nil)) {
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
        .frame(minWidth: 380, minHeight: 480)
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
