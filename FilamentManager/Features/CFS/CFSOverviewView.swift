import SwiftData
import SwiftUI

struct CFSOverviewView: View {
    @State private var viewModel: CFSViewModel
    @State private var selectedSlot: CFSSlotDisplay?
    private let syncCoordinator: LANSyncCoordinator

    init(dependencies: AppDependencies) {
        syncCoordinator = dependencies.syncCoordinator
        _viewModel = State(
            initialValue: CFSViewModel(
                service: dependencies.cfsSlotService,
                inventory: dependencies.inventoryRepository
            )
        )
    }

    var body: some View {
        ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 250), spacing: 16)],
                spacing: 16
            ) {
                ForEach(viewModel.slots) { slot in
                    Button {
                        selectedSlot = slot
                    } label: {
                        slotCard(slot)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()

            Label(
                "CFS 自动识别需先用 K2 实机验证；当前绑定由你确认。",
                systemImage: "info.circle"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
        }
        .navigationTitle("CFS")
        .sheet(item: $selectedSlot) { slot in
            SlotBindingSheet(
                slot: slot,
                spools: viewModel.eligibleSpools,
                assign: { try viewModel.assign(spoolID: $0, slotIndex: slot.slotIndex) },
                unassign: { try viewModel.unassign(slotIndex: slot.slotIndex) }
            )
        }
        .onAppear { viewModel.refresh() }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
        .alert(
            "无法读取 CFS",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("好") { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func slotCard(_ slot: CFSSlotDisplay) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(slot.name)
                    .font(.title2.bold())
                Spacer()
                Image(systemName: slot.spool == nil ? "circle.dashed" : "checkmark.circle.fill")
                    .foregroundStyle(slot.spool == nil ? Color.secondary : Color.green)
            }
            if let spool = slot.spool {
                SpoolRow(spool: spool, slotName: slot.name)
            } else {
                Text("未绑定耗材")
                    .foregroundStyle(.secondary)
                Text("点击选择库存卷")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            slot.spool.map { "\(slot.name)，已绑定 \($0.brand) \($0.colorName)" }
                ?? "\(slot.name)，未绑定"
        )
    }
}
