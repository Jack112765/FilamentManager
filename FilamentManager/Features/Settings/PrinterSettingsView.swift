import SwiftUI

struct PrinterSettingsView: View {
    @Bindable var controller: PrinterConnectionController

    var body: some View {
        Form {
            Section("局域网连接与 CFS 同步") {
                Text("通过局域网只读查询 K2 打印机状态与 CFS 四槽信息，不用于任务导入、自动扣料或发送任何控制指令。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("IP 地址或主机名", text: $controller.host)
                    .textContentType(.URL)
                TextField(
                    "端口",
                    value: $controller.port,
                    format: .number.grouping(.never)
                )
                SecureField("Moonraker API Key（可选）", text: $controller.apiKey)
                HStack {
                    Button("自动搜索 K2") {
                        Task { await controller.discoverAndConnect() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(controller.isBusy)

                    Button("连接") {
                        Task { await controller.connect() }
                    }
                    .disabled(controller.isBusy)

                    if controller.isConnected {
                        Button("刷新 CFS") {
                            Task { await controller.refreshCFS() }
                        }
                        .disabled(controller.isBusy)

                        Button("断开", role: .destructive, action: controller.disconnect)
                    }
                }
            }

            Section("状态") {
                LabeledContent("连接", value: controller.statusText)
                if let hostname = controller.printerHostname {
                    LabeledContent("设备名称", value: hostname)
                }
                if let lastSeenAt = controller.lastSeenAt {
                    LabeledContent(
                        "最后同步",
                        value: lastSeenAt.formatted(date: .abbreviated, time: .shortened)
                    )
                }
                LabeledContent("CFS 状态", value: controller.cfsStatusText)
            }

            if case .verified(let telemetry) = controller.cfsAvailability {
                Section("CFS 槽位检测（A1–A4）") {
                    ForEach(telemetry.slots) { slot in
                        HStack(spacing: 10) {
                            if let hex = slot.colorHex {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 16, height: 16)
                                    .overlay(Circle().stroke(.secondary.opacity(0.3)))
                            }
                            Text(slot.name)
                                .font(.headline)
                            Spacer()
                            if slot.isPresent {
                                let colorLabel = slot.colorHex.map(K2CFSParser.inferColorName(for:)) ?? "未知颜色"
                                Text("\(slot.material ?? "未知材质") · \(colorLabel)")
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("空槽")
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }

            if !controller.availableObjects.isEmpty {
                Section("可用 Moonraker 对象") {
                    Text(controller.availableObjects.joined(separator: "、"))
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }

            Section {
                Label(
                    "本 App 只读取状态，不会启动、暂停、取消打印或发送 G-code。",
                    systemImage: "lock.shield"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("K2 打印机与 CFS")
    }
}
