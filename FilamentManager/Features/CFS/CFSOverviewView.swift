import SwiftData
import SwiftUI

struct CFSOverviewView: View {
    @State private var viewModel: CFSViewModel
    @State private var selectedSlot: CFSSlotDisplay?
    private let dependencies: AppDependencies
    private let syncCoordinator: LANSyncCoordinator
    private let printerController: PrinterConnectionController

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        syncCoordinator = dependencies.syncCoordinator
        printerController = dependencies.printerController
        _viewModel = State(
            initialValue: CFSViewModel(
                service: dependencies.cfsSlotService,
                inventory: dependencies.inventoryRepository,
                printerController: dependencies.printerController
            )
        )
    }

    var body: some View {
        ScrollView {
            k2SyncCard
                .padding([.horizontal, .top])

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
                "局域网同步仅只读查询打印机 CFS 状态；槽位与库存卷的最终绑定仍由你确认。",
                systemImage: "info.circle"
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal)
        }
        .navigationTitle("CFS")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: triggerOneClickSync) {
                    Label("一键同步 CFS", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(viewModel.isSyncingCFS || printerController.isBusy)
                .accessibilityIdentifier("one-click-sync-cfs")
            }
        }
        .sheet(item: $selectedSlot) { slot in
            SlotBindingSheet(
                slot: slot,
                spools: viewModel.eligibleSpools,
                assign: {
                    try viewModel.assign(spoolID: $0, slotIndex: slot.slotIndex)
                    dependencies.notifyLocalDataChanged()
                },
                unassign: {
                    try viewModel.unassign(slotIndex: slot.slotIndex)
                    dependencies.notifyLocalDataChanged()
                },
                createAndAssign: { externalSlot, brand, weight in
                    try viewModel.createSpoolAndAssign(
                        for: externalSlot,
                        brand: brand,
                        nominalWeightG: weight
                    )
                    dependencies.notifyLocalDataChanged()
                }
            )
        }
        .onAppear { viewModel.refresh() }
        .onChange(of: syncCoordinator.lastSyncAt) { _, _ in viewModel.refresh() }
        .onChange(of: dependencies.localDataRevision) { _, _ in viewModel.refresh() }
        .onChange(of: printerController.lastSeenAt) { _, _ in viewModel.refresh() }
        .task {
            let isUITesting = ProcessInfo.processInfo.arguments.contains("-ui-testing")
            guard !isUITesting,
                  !printerController.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return }
            await printerController.refreshCFS()
            viewModel.refresh()
        }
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

    @ViewBuilder
    private var k2SyncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("局域网 K2 CFS 一键同步", systemImage: "printer.dotmatrix.filled.and.paper")
                    .font(.headline)
                Spacer()
                if viewModel.isSyncingCFS || printerController.isBusy {
                    ProgressView()
                        .controlSize(.small)
                } else if printerController.isConnected {
                    Button {
                        Task {
                            await printerController.refreshCFS()
                            viewModel.refresh()
                        }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("仅刷新检测状态")
                }
            }

            if case .verified(let telemetry) = printerController.cfsAvailability {
                HStack(spacing: 12) {
                    Text(printerController.printerHostname ?? printerController.host)
                        .font(.subheadline.weight(.medium))
                    if let temp = telemetry.temperatureCelsius {
                        Label("\(temp)°C", systemImage: "thermometer.medium")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let humidity = telemetry.humidityPercent {
                        Label("湿度 \(humidity)%", systemImage: "humidity")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let firmware = telemetry.firmwareVersion {
                        Text("v\(firmware)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                Text(printerController.isConnected ? printerController.cfsStatusText : printerController.statusText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button(action: triggerOneClickSync) {
                    Label("一键同步 CFS", systemImage: "arrow.triangle.2.circlepath")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(viewModel.isSyncingCFS || printerController.isBusy)

                if viewModel.hasPendingSuggestions {
                    Button {
                        do {
                            let applied = try viewModel.applySuggestedBindings()
                            if applied > 0 {
                                dependencies.notifyLocalDataChanged()
                            }
                        } catch {
                            viewModel.errorMessage = error.localizedDescription
                        }
                    } label: {
                        Label("仅匹配现有库存", systemImage: "wand.and.stars")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if let summary = viewModel.lastSyncSummary {
                Label(summary, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func triggerOneClickSync() {
        Task {
            let succeeded = await viewModel.performOneClickSync()
            if succeeded {
                dependencies.notifyLocalDataChanged()
            }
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

            if let ext = slot.externalSlot {
                Divider()
                if ext.isPresent {
                    let colorName = ext.colorHex.map(K2CFSParser.inferColorName(for:)) ?? "未知颜色"
                    HStack(spacing: 6) {
                        if let hex = ext.colorHex {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 12, height: 12)
                                .overlay(Circle().stroke(.secondary.opacity(0.35)))
                        }
                        Text("打印机：\(ext.material ?? "耗材") · \(colorName)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if slot.isMatchingExternal {
                            Text("一致")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.green)
                        } else if slot.spool == nil {
                            Text(slot.suggestedSpool == nil ? "点击入库" : "有推荐卷")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        } else {
                            Text("与绑定不同")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                } else if viewModel.externalTelemetry?.isConnected == true {
                    Text("打印机检测：空槽")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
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
