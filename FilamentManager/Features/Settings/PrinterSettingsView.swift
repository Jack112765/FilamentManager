import SwiftUI

struct PrinterSettingsView: View {
    @Bindable var controller: PrinterConnectionController

    var body: some View {
        Form {
            Section("实验性只读诊断") {
                Text("Creality 官方校准资料只说明可访问本地 Fluidd，并不代表 K2/CFS 对外开放任务或固件 API。这里仅用于兼容性诊断，不会导入任务或自动扣料。")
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
                    Button("尝试只读连接") {
                        Task { await controller.connect() }
                    }
                    .buttonStyle(.borderedProminent)
                    if controller.isConnected {
                        Button("断开", action: controller.disconnect)
                    }
                }
            }

            Section("状态") {
                LabeledContent("连接", value: controller.statusText)
                if let lastSeenAt = controller.lastSeenAt {
                    LabeledContent(
                        "最后连接",
                        value: lastSeenAt.formatted(date: .abbreviated, time: .shortened)
                    )
                }
                LabeledContent("CFS 自动识别", value: controller.cfsStatusText)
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
        .navigationTitle("实验性打印机状态")
    }
}
