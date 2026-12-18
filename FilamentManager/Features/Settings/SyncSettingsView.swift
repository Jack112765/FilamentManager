import SwiftUI

struct SyncSettingsView: View {
    let dependencies: AppDependencies
    @State private var pairingCode = ""
    @State private var selectedHub: DiscoveredHub?

    var body: some View {
        Form {
            Section("状态") {
                LabeledContent("连接", value: dependencies.syncCoordinator.statusText)
                LabeledContent(
                    "待同步操作",
                    value: dependencies.syncCoordinator.queuedOperationCount.formatted()
                )
                if let date = dependencies.syncCoordinator.lastSyncAt {
                    LabeledContent(
                        "最后同步",
                        value: date.formatted(date: .abbreviated, time: .shortened)
                    )
                }
#if !os(macOS)
                if dependencies.syncCoordinator.role == .client,
                   !dependencies.syncCoordinator.authorizedPeers.isEmpty {
                    Button("立即同步") {
                        dependencies.syncCoordinator.synchronizeAll()
                    }
                }
#endif
            }

#if os(macOS)
            Section("Mac 同步中心") {
                LabeledContent("设备名称", value: dependencies.peerSession.localPeerID.displayName)
                LabeledContent("一次性配对码") {
                    Text(dependencies.pairingService.currentCode.code)
                        .font(.title2.monospacedDigit().bold())
                        .textSelection(.enabled)
                }
                Button("生成新配对码") {
                    dependencies.pairingService.refreshCode()
                }
                LabeledContent(
                    "已连接设备",
                    value: dependencies.peerSession.connectedPeers.count.formatted()
                )
                Text("Mac 保存主数据库。iPhone/iPad 只在同一局域网且 App 活跃时自动同步。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
#else
            Section("发现的 Mac") {
                if dependencies.hubBrowser.hubs.isEmpty {
                    Text("正在同一 Wi-Fi 中查找同步中心…")
                        .foregroundStyle(.secondary)
                }
                ForEach(dependencies.hubBrowser.hubs) { hub in
                    HStack {
                        Button {
                            selectedHub = hub
                        } label: {
                            Label(hub.peerID.displayName, systemImage: "desktopcomputer")
                        }
                        Spacer()
                        if dependencies.pairingService.savedHubToken(hubName: hub.peerID.displayName) != nil {
                            Button("忘记此 Mac", role: .destructive) {
                                dependencies.syncCoordinator.forgetHub(hub.peerID.displayName)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }

            if let selectedHub {
                Section("与 \(selectedHub.peerID.displayName) 配对") {
                    TextField("Mac 上显示的六位配对码", text: $pairingCode)
                        .keyboardType(.numberPad)
                        .textContentType(.oneTimeCode)
                    Button("连接并配对") {
                        dependencies.syncCoordinator.pair(with: pairingCode, hub: selectedHub)
                        dependencies.hubBrowser.connect(selectedHub)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(pairingCode.count != 6)
                }
            }
#endif
        }
        .formStyle(.grouped)
        .navigationTitle("局域网同步")
    }
}

