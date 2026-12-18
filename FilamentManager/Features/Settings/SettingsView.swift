import SwiftUI

struct SettingsView: View {
    let dependencies: AppDependencies

    var body: some View {
        List {
            Section("连接") {
                NavigationLink(value: SettingsDestination.sync) {
                    SettingsRow(
                        title: "局域网同步",
                        subtitle: dependencies.syncCoordinator.statusText,
                        symbol: "network"
                    )
                }

                NavigationLink(value: SettingsDestination.printer) {
                    SettingsRow(
                        title: "K2 打印机与 CFS 同步",
                        subtitle: dependencies.printerController.statusText,
                        symbol: "printer"
                    )
                }
            }

            Section("库存") {
                NavigationLink(value: SettingsDestination.templates) {
                    SettingsRow(
                        title: "常用模板",
                        subtitle: "品牌、材质和标准重量",
                        symbol: "doc.on.doc"
                    )
                }
            }

            Section("关于") {
                LabeledContent("版本", value: "1.0")
                LabeledContent("数据位置", value: "本机与家庭局域网")
                Text("使用免费 Personal Team 安装时，iPhone 上的 App 通常需要每 7 天通过 Xcode 重新安装。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("设置")
        .navigationDestination(for: SettingsDestination.self) { destination in
            switch destination {
            case .sync:
                SyncSettingsView(dependencies: dependencies)
            case .printer:
                PrinterSettingsView(controller: dependencies.printerController)
            case .templates:
                TemplateListView(
                    repository: dependencies.templateRepository,
                    syncCoordinator: dependencies.syncCoordinator
                )
            }
        }
    }
}

private enum SettingsDestination: Hashable {
    case sync
    case printer
    case templates
}

private struct SettingsRow: View {
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: symbol)
                .frame(width: 26)
        }
    }
}
