import SwiftUI

private enum InventorySheet: Identifiable {
    case create
    case detail(UUID)
    case edit(UUID)
    case calibrate(UUID)

    var id: String {
        switch self {
        case .create: "create"
        case .detail(let id): "detail-\(id)"
        case .edit(let id): "edit-\(id)"
        case .calibrate(let id): "calibrate-\(id)"
        }
    }
}

struct InventoryListView: View {
    @State private var viewModel: InventoryViewModel
    @State private var sheet: InventorySheet?
    private let syncCoordinator: LANSyncCoordinator

    init(dependencies: AppDependencies) {
        syncCoordinator = dependencies.syncCoordinator
        _viewModel = State(
            initialValue: InventoryViewModel(
                inventory: dependencies.inventoryRepository,
                templates: dependencies.templateRepository,
                slots: dependencies.cfsSlotService
            )
        )
    }

    var body: some View {
        Group {
            if viewModel.filteredSpools.isEmpty {
                ContentUnavailableView {
                    Label("还没有耗材", systemImage: "shippingbox")
                } description: {
                    Text("手动录入一卷耗材，或从常用模板快速创建。")
                } actions: {
                    Button("添加耗材") { sheet = .create }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                List(viewModel.filteredSpools) { spool in
                    Button {
                        sheet = .detail(spool.id)
                    } label: {
                        SpoolRow(spool: spool, slotName: viewModel.slotName(for: spool.id))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .navigationTitle("库存")
        .searchable(text: $viewModel.searchText, prompt: "品牌、材质或颜色")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    Button("全部材质") { viewModel.materialFilter = nil }
                    ForEach(MaterialType.common) { material in
                        Button(material.rawValue) { viewModel.materialFilter = material }
                    }
                } label: {
                    Label(
                        viewModel.materialFilter?.rawValue ?? "筛选材质",
                        systemImage: "line.3.horizontal.decrease.circle"
                    )
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    sheet = .create
                } label: {
                    Label("添加耗材", systemImage: "plus")
                }
                .accessibilityIdentifier("add-spool")
            }
        }
        .sheet(item: $sheet) { destination in
            switch destination {
            case .create:
                SpoolEditorView(viewModel: viewModel)
            case .detail(let id):
                if let spool = viewModel.spools.first(where: { $0.id == id }) {
                    SpoolDetailView(
                        spool: spool,
                        edit: { sheet = .edit(id) },
                        calibrate: { sheet = .calibrate(id) },
                        archive: {
                            do {
                                try viewModel.archive(spoolID: id)
                            } catch {
                                viewModel.errorMessage = error.localizedDescription
                            }
                            sheet = nil
                        }
                    )
                }
            case .edit(let id):
                if let spool = viewModel.spools.first(where: { $0.id == id }) {
                    SpoolEditorView(viewModel: viewModel, spool: spool)
                }
            case .calibrate(let id):
                if let spool = viewModel.spools.first(where: { $0.id == id }) {
                    CalibrationSheet(spool: spool) { netWeight in
                        try viewModel.calibrate(spoolID: id, netWeightG: netWeight)
                    }
                }
            }
        }
        .alert(
            "发生错误",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button("好") { viewModel.errorMessage = nil }
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .onAppear { viewModel.refresh() }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
    }
}
