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
    @State private var confirmingDepleteSpool: FilamentSpoolModel?
    private let dependencies: AppDependencies
    private let syncCoordinator: LANSyncCoordinator

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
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
            if viewModel.spools.isEmpty {
                ContentUnavailableView {
                    Label("还没有耗材", systemImage: "shippingbox")
                } description: {
                    Text("手动录入一卷耗材，或从常用模板快速创建。")
                } actions: {
                    Button("添加耗材") { sheet = .create }
                        .buttonStyle(.borderedProminent)
                }
            } else if viewModel.filteredSpools.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的耗材", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("当前搜索或筛选条件下没有耗材卷。")
                } actions: {
                    Button("重置筛选") {
                        viewModel.searchText = ""
                        viewModel.materialFilter = nil
                        viewModel.statusFilter = .all
                    }
                }
            } else {
                List {
                    if !viewModel.availableFilteredSpools.isEmpty {
                        if !viewModel.depletedFilteredSpools.isEmpty {
                            Section("可用耗材（\(viewModel.availableFilteredSpools.count)）") {
                                ForEach(viewModel.availableFilteredSpools) { spool in
                                    availableSpoolRow(spool)
                                }
                            }
                        } else {
                            ForEach(viewModel.availableFilteredSpools) { spool in
                                availableSpoolRow(spool)
                            }
                        }
                    }

                    if !viewModel.depletedFilteredSpools.isEmpty {
                        Section("已耗尽（\(viewModel.depletedFilteredSpools.count)）") {
                            ForEach(viewModel.depletedFilteredSpools) { spool in
                                spoolRowButton(spool)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("库存")
        .searchable(text: $viewModel.searchText, prompt: "品牌、材质或颜色")
        .toolbar {
            ToolbarItem(placement: .secondaryAction) {
                Menu {
                    Picker("库存状态", selection: $viewModel.statusFilter) {
                        Text("全部状态").tag(InventoryStatusFilter.all)
                        Text("仅看可用").tag(InventoryStatusFilter.available)
                        Text("仅看已耗尽").tag(InventoryStatusFilter.depleted)
                    }
                    Divider()
                    Button("全部材质") { viewModel.materialFilter = nil }
                    ForEach(MaterialType.common) { material in
                        Button(material.rawValue) { viewModel.materialFilter = material }
                    }
                } label: {
                    Label(
                        filterMenuLabel,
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
        .sheet(item: $sheet, onDismiss: {
            dependencies.notifyLocalDataChanged()
        }) { destination in
            switch destination {
            case .create:
                SpoolEditorView(viewModel: viewModel)
            case .detail(let id):
                if let spool = viewModel.spools.first(where: { $0.id == id }) {
                    SpoolDetailView(
                        spool: spool,
                        slotName: viewModel.slotName(for: spool.id),
                        edit: { sheet = .edit(id) },
                        calibrate: { sheet = .calibrate(id) },
                        markDepleted: {
                            markDepleted(spoolID: id)
                            sheet = nil
                        },
                        archive: {
                            do {
                                try viewModel.archive(spoolID: id)
                                dependencies.notifyLocalDataChanged()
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
                        dependencies.notifyLocalDataChanged()
                    }
                }
            }
        }
        .confirmationDialog(
            "将这卷耗材注销为已耗尽？",
            isPresented: Binding(
                get: { confirmingDepleteSpool != nil },
                set: { if !$0 { confirmingDepleteSpool = nil } }
            ),
            titleVisibility: .visible,
            presenting: confirmingDepleteSpool
        ) { spool in
            Button("确认标记为已耗尽") {
                markDepleted(spoolID: spool.id)
                confirmingDepleteSpool = nil
            }
            Button("取消", role: .cancel) { confirmingDepleteSpool = nil }
        } message: { spool in
            Text("会保留“\(spool.brand) · \(spool.colorName)”的数据库记录和历史打印扣减明细，仅将状态标记为“已耗尽”并将剩余重量归零。")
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
        .onChange(of: dependencies.localDataRevision) { _, _ in viewModel.refresh() }
    }

    private var filterMenuLabel: String {
        if let material = viewModel.materialFilter {
            return material.rawValue
        }
        return switch viewModel.statusFilter {
        case .all: "筛选"
        case .available: "仅看可用"
        case .depleted: "仅看已耗尽"
        }
    }

    private func spoolRowButton(_ spool: FilamentSpoolModel) -> some View {
        Button {
            sheet = .detail(spool.id)
        } label: {
            SpoolRow(spool: spool, slotName: viewModel.slotName(for: spool.id))
        }
        .buttonStyle(.plain)
    }

    private func availableSpoolRow(_ spool: FilamentSpoolModel) -> some View {
        spoolRowButton(spool)
            .swipeActions(edge: .trailing) {
                Button {
                    confirmingDepleteSpool = spool
                } label: {
                    Label("用完注销", systemImage: "tray.and.arrow.down")
                }
                .tint(.orange)
            }
    }

    private func markDepleted(spoolID: UUID) {
        do {
            try viewModel.markDepleted(spoolID: spoolID)
            dependencies.notifyLocalDataChanged()
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }
}
