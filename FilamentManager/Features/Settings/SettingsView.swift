import SwiftUI

struct SettingsView: View {
    let dependencies: AppDependencies

    var body: some View {
        List {
            Section("连接") {
                NavigationLink {
                    SyncSettingsView(dependencies: dependencies)
                } label: {
                    SettingsRow(
                        title: "局域网同步",
                        subtitle: dependencies.syncCoordinator.statusText,
                        symbol: "network"
                    )
                }

#if os(macOS)
                if let controller = dependencies.printerController {
                    NavigationLink {
                        PrinterSettingsView(controller: controller)
                    } label: {
                        SettingsRow(
                            title: "实验性打印机状态",
                            subtitle: "不用于任务导入或扣料",
                            symbol: "printer"
                        )
                    }
                }
#else
                SettingsRow(
                    title: "打印任务来源",
                    subtitle: "请在任务页导入截图",
                    symbol: "photo.badge.plus"
                )
#endif
            }

            Section("库存") {
                NavigationLink {
                    TemplateListView(repository: dependencies.templateRepository)
                } label: {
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
    }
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
