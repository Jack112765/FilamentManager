import SwiftUI

enum AppSection: String, CaseIterable, Identifiable {
    case inventory
    case cfs
    case jobs
    case settings

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .inventory: "库存"
        case .cfs: "CFS"
        case .jobs: "任务"
        case .settings: "设置"
        }
    }

    var symbol: String {
        switch self {
        case .inventory: "shippingbox"
        case .cfs: "square.grid.2x2"
        case .jobs: "printer"
        case .settings: "gearshape"
        }
    }
}

struct PlatformRootView: View {
    let dependencies: AppDependencies
    @State private var selection: AppSection? = .inventory

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbol)
                    .tag(section)
            }
            .navigationTitle("耗材管家")
        } detail: {
            destination(selection ?? .inventory)
        }
    }

    @ViewBuilder
    private func destination(_ section: AppSection) -> some View {
        switch section {
        case .inventory:
            InventoryListView(dependencies: dependencies)
        case .cfs:
            CFSOverviewView(dependencies: dependencies)
        case .jobs:
            JobsListView(dependencies: dependencies)
        case .settings:
            SettingsView(dependencies: dependencies)
        }
    }
}
