import SwiftUI

struct RootView: View {
    let dependencies: AppDependencies

#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif

    var body: some View {
#if os(iOS)
        if horizontalSizeClass == .compact {
            CompactRootView(dependencies: dependencies)
        } else {
            PlatformRootView(dependencies: dependencies)
        }
#else
        PlatformRootView(dependencies: dependencies)
#endif
    }
}

#if os(iOS)
private struct CompactRootView: View {
    let dependencies: AppDependencies

    var body: some View {
        TabView {
            ForEach(AppSection.allCases) { section in
                NavigationStack {
                    destination(section)
                }
                .tabItem {
                    Label(section.title, systemImage: section.symbol)
                }
            }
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
#endif
